//! # crate2nix
//!
//! Internal library for the crate2nix binary. This is not meant to be used separately, I just enjoy
//! writing doc tests ;)
//!
//! [Repository](https://github.com/kolloch/crate2nix)

#![forbid(unsafe_code)]
#![deny(missing_docs)]

use std::env;
use std::path::PathBuf;
use std::{
    collections::{BTreeMap, HashMap, HashSet, VecDeque},
    path::Path,
};

use anyhow::format_err;
use anyhow::Context;
use anyhow::Error;
use cargo_metadata::Metadata;
use cargo_metadata::PackageId;
use metadata::MergedMetadata;
use serde::Deserialize;
use serde::Serialize;

use crate::metadata::IndexedMetadata;
use crate::resolve::{CrateDerivation, ResolvedSource};
use itertools::Itertools;
use resolve::CratesIoSource;

mod cargo_config;
mod command;
pub mod config;
pub mod json_output;
mod lints;
mod lock;
mod metadata;
pub mod nix_build;
mod prefetch;
pub mod profiles;
pub mod render;
mod resolve;
pub mod sources;
#[cfg(test)]
pub mod test;
pub mod util;

/// The resolved build info and the input for rendering the build.nix.tera template.
#[derive(Debug, Deserialize, Serialize)]
pub struct BuildInfo {
    /// The package ID of the root crate.
    pub root_package_id: Option<PackageId>,
    /// Workspaces member package IDs by package names.
    pub workspace_members: BTreeMap<String, PackageId>,
    /// Registries used by the crates.
    pub registries: BTreeMap<String, String>,
    /// Build info for all crates needed for this build.
    pub crates: Vec<CrateDerivation>,
    /// For convenience include the source for tests.
    pub indexed_metadata: IndexedMetadata,
    /// The generation configuration.
    pub info: GenerateInfo,
    /// The generation configuration.
    pub config: GenerateConfig,
    /// Workspace root directory path (from cargo metadata).
    pub workspace_root: Option<String>,
    /// Cargo's feature resolver version of the workspace ("1", "2", ...).
    pub resolver_version: String,
    /// The resolved cargo profiles of the workspace, by name.
    #[serde(default)]
    pub profiles: profiles::Profiles,
    /// The directories to read `.cargo/config.toml` from, innermost first,
    /// as Nix paths relative to the generated `Cargo.nix`.
    #[serde(default)]
    pub cargo_config_dirs: Vec<String>,
}

impl BuildInfo {
    /// Return the `NixBuildInfo` data ready for rendering the nix build file.
    pub fn for_config(info: &GenerateInfo, config: &GenerateConfig) -> Result<BuildInfo, Error> {
        let merged = {
            let mut metadatas = Vec::new();
            for cargo_toml in &config.cargo_toml {
                metadatas.push(cargo_metadata(config, cargo_toml)?);
            }
            metadata::MergedMetadata::merge(metadatas)?
        };

        let indexed_metadata = IndexedMetadata::new_from_merged(&merged).map_err(|e| {
            format_err!(
                "while indexing metadata for {:#?}: {}",
                config
                    .cargo_toml
                    .iter()
                    .map(|p| p.to_string_lossy())
                    .collect::<Vec<_>>(),
                e
            )
        })?;
        let mut default_nix = BuildInfo::new(info, config, indexed_metadata)?;

        default_nix.prune_unneeded_crates();

        if default_nix
            .crates
            .iter()
            .any(|c| matches!(c.source, ResolvedSource::LocalDirectory(_)))
        {
            resolve::fill_nested_local_crates(
                &mut default_nix.crates,
                &ResolvedSource::output_directory(config)?,
            );
        }

        prefetch_and_fill_crates_sha256(config, &merged, &mut default_nix)?;

        prefetch_and_fill_registries(config, &mut default_nix)?;

        Ok(default_nix)
    }

    fn prune_unneeded_crates(&mut self) {
        let mut queue: VecDeque<&PackageId> = self
            .root_package_id
            .iter()
            .chain(self.workspace_members.values())
            .collect();
        let mut reachable = HashSet::new();
        let indexed_crates: BTreeMap<_, _> =
            self.crates.iter().map(|c| (&c.package_id, c)).collect();
        while let Some(next_package_id) = queue.pop_back() {
            if !reachable.insert(next_package_id.clone()) {
                continue;
            }

            queue.extend(
                indexed_crates
                    .get(next_package_id)
                    .iter()
                    .flat_map(|c| {
                        c.dependencies
                            .iter()
                            .chain(c.build_dependencies.iter())
                            .chain(c.dev_dependencies.iter())
                    })
                    .map(|d| &d.package_id),
            );
        }
        self.crates.retain(|c| reachable.contains(&c.package_id));
    }

    fn new(
        info: &GenerateInfo,
        config: &GenerateConfig,
        metadata: IndexedMetadata,
    ) -> Result<BuildInfo, Error> {
        let generate_json = match &config.generate_json {
            Some(path) => path.clone(),
            None => crate::config::generate_json_in(
                config
                    .crate_hashes_json
                    .parent()
                    .expect("crate-hashes.json has parent dir"),
            )?,
        };
        let crate2nix_json = crate::config::Config::read_from_or_default(&generate_json)?;

        Ok(BuildInfo {
            root_package_id: metadata.root.clone(),
            workspace_members: metadata
                .workspace_members
                .iter()
                .flat_map(|pkg_id| {
                    metadata
                        .pkgs_by_id
                        .get(pkg_id)
                        .map(|pkg| (pkg.name.to_string(), pkg_id.clone()))
                })
                .collect(),
            registries: BTreeMap::new(),
            crates: metadata
                .pkgs_by_id
                .values()
                .map(|package| {
                    CrateDerivation::resolve(config, &crate2nix_json, &metadata, package)
                })
                .collect::<Result<_, Error>>()?,
            workspace_root: metadata.workspace_root.clone(),
            resolver_version: match &metadata.workspace_root {
                Some(workspace_root) => resolver_version(Path::new(workspace_root))?,
                None => "1".to_string(),
            },
            profiles: workspace_profiles(&metadata)?,
            cargo_config_dirs: match &metadata.workspace_root {
                Some(workspace_root) => {
                    cargo_config::nix_config_dirs(config, Path::new(workspace_root))?
                }
                None => Vec::new(),
            },
            indexed_metadata: metadata,
            info: info.clone(),
            config: config.clone(),
        })
    }
}

/// Returns the resolved profiles of the workspace of `metadata`, and warns
/// about profiles in other manifests, which are ignored.
fn workspace_profiles(metadata: &IndexedMetadata) -> Result<profiles::Profiles, Error> {
    match &metadata.workspace_root {
        Some(workspace_root) => {
            let workspace_root = Path::new(workspace_root);
            profiles::warn_about_ignored_profiles(
                workspace_root,
                metadata
                    .workspace_members
                    .iter()
                    .filter_map(|pkg_id| metadata.pkgs_by_id.get(pkg_id))
                    .map(|pkg| pkg.manifest_path.as_std_path()),
            );
            profiles::read_profiles(workspace_root)
        }
        None => profiles::resolve_profiles(&toml::Table::new()),
    }
}

/// Returns Cargo's feature resolver version for the workspace at `workspace_root`.
///
/// Cargo reads it from the root manifest only: an explicit `resolver`, else the
/// root package's edition.
fn resolver_version(workspace_root: &Path) -> Result<String, Error> {
    let manifest_path = workspace_root.join("Cargo.toml");
    let manifest: toml::Value = toml::from_str(
        &std::fs::read_to_string(&manifest_path)
            .with_context(|| format!("while reading {}", manifest_path.display()))?,
    )
    .with_context(|| format!("while parsing {}", manifest_path.display()))?;
    Ok(resolver_version_of_manifest(&manifest).to_string())
}

fn resolver_version_of_manifest(manifest: &toml::Value) -> &str {
    let get = |path: &[&str]| path.iter().try_fold(manifest, |value, key| value.get(key));
    let get_str = |path: &[&str]| get(path)?.as_str();
    if let Some(resolver) =
        get_str(&["workspace", "resolver"]).or(get_str(&["package", "resolver"]))
    {
        return resolver;
    }
    let edition = get_str(&["package", "edition"]).or_else(|| {
        get(&["package", "edition", "workspace"])?;
        get_str(&["workspace", "package", "edition"])
    });
    // Editions before 2021 (and a missing edition, which means 2015) imply
    // resolver "1", 2021 implies "2", and 2024 and later "3".
    match edition.and_then(|edition| edition.parse::<u32>().ok()) {
        Some(year) if year >= 2024 => "3",
        Some(year) if year >= 2021 => "2",
        _ => "1",
    }
}

#[test]
fn resolver_version_from_manifest() {
    let version = |manifest: &str| {
        resolver_version_of_manifest(&toml::from_str(manifest).unwrap()).to_string()
    };
    assert_eq!(version("[workspace]\nmembers = []"), "1");
    assert_eq!(version("[workspace]\nresolver = \"2\""), "2");
    assert_eq!(version("[package]\nname = \"a\"\nedition = \"2018\""), "1");
    assert_eq!(version("[package]\nname = \"a\"\nedition = \"2021\""), "2");
    assert_eq!(version("[package]\nname = \"a\"\nedition = \"2024\""), "3");
    assert_eq!(version("[package]\nname = \"a\"\nedition = \"2027\""), "3");
    assert_eq!(version("[package]\nname = \"a\""), "1");
    assert_eq!(
        version("[workspace]\nresolver = \"3\"\n[package]\nname = \"a\"\nedition = \"2018\""),
        "3"
    );
    assert_eq!(
        version("[package]\nname = \"a\"\nedition = \"2021\"\nresolver = \"1\""),
        "1"
    );
    assert_eq!(
        version(
            "[package]\nname = \"a\"\nedition.workspace = true\n\
             [workspace.package]\nedition = \"2021\""
        ),
        "2"
    );
}

/// Call `cargo metadata` and return result.
fn cargo_metadata(config: &GenerateConfig, cargo_toml: &Path) -> Result<Metadata, Error> {
    let mut cmd = cargo_metadata::MetadataCommand::new();
    let mut other_options = config.other_metadata_options.clone();
    if config.locked {
        other_options.push("--locked".into());
    }
    cmd.manifest_path(cargo_toml).other_options(&*other_options);
    cmd.exec().map_err(|e| {
        format_err!(
            "while retrieving metadata about {}: {}",
            &cargo_toml.to_string_lossy(),
            e
        )
    })
}

/// Prefetch hashes when necessary.
fn prefetch_and_fill_crates_sha256(
    config: &GenerateConfig,
    merged: &MergedMetadata,
    default_nix: &mut BuildInfo,
) -> Result<(), Error> {
    let mut from_lock_file: HashMap<PackageId, String> =
        extract_hashes_from_lockfile(config, merged, default_nix)?;
    for (_package_id, hash) in from_lock_file.iter_mut() {
        let bytes =
            hex::decode(&hash).map_err(|e| format_err!("while decoding '{}': {}", hash, e))?;
        *hash = nix_base32::to_nix_base32(&bytes);
    }

    let prefetched = prefetch::prefetch(
        config,
        &from_lock_file,
        &default_nix.crates,
        &default_nix.indexed_metadata.id_shortener,
    )
    .map_err(|e| format_err!("while prefetching crates for calculating sha256: {}", e))?;

    for package in default_nix.crates.iter_mut() {
        if package.source.sha256().is_none() {
            if let Some(hash) = prefetched
                .get(
                    default_nix
                        .indexed_metadata
                        .id_shortener
                        .lengthen_ref(&package.package_id),
                )
                .or_else(|| from_lock_file.get(&package.package_id))
            {
                package.source = package.source.with_sha256(hash.clone());
            }
        }
    }

    Ok(())
}

/// Prefetch hashes when necessary.
fn prefetch_and_fill_registries(
    config: &GenerateConfig,
    default_nix: &mut BuildInfo,
) -> Result<(), Error> {
    default_nix.registries = prefetch::prefetch_registries(config, &default_nix.crates)
        .map_err(|e| format_err!("while prefetching crates for calculating sha256: {}", e))?;

    Ok(())
}

fn extract_hashes_from_lockfile(
    config: &GenerateConfig,
    merged: &MergedMetadata,
    default_nix: &mut BuildInfo,
) -> Result<HashMap<PackageId, String>, Error> {
    if !config.use_cargo_lock_checksums {
        return Ok(HashMap::new());
    }

    let mut hashes: HashMap<PackageId, String> = HashMap::new();

    for cargo_toml in &config.cargo_toml {
        let lock_file_path = cargo_toml.parent().unwrap().join("Cargo.lock");
        let lock_file = crate::lock::EncodableResolve::load_lock_file(&lock_file_path)?;
        lock_file
            .get_hashes_by_package_id(merged, &mut hashes)
            .context(format!(
                "while parsing checksums from Lockfile {}",
                &lock_file_path.to_string_lossy()
            ))?;
    }

    let hashes_with_shortened_ids: HashMap<PackageId, String> = hashes
        .into_iter()
        .map(|(package_id, hash)| {
            (
                default_nix
                    .indexed_metadata
                    .id_shortener
                    .shorten_owned(package_id),
                hash,
            )
        })
        .collect();

    let mut missing_hashes = Vec::new();
    for package in default_nix.crates.iter_mut().filter(|c| match &c.source {
        ResolvedSource::CratesIo(CratesIoSource { sha256, .. }) if sha256.is_none() => {
            !hashes_with_shortened_ids.contains_key(&c.package_id)
        }
        _ => false,
    }) {
        missing_hashes.push(format!("{} {}", package.crate_name, package.version));
    }
    if !missing_hashes.is_empty() {
        eprintln!(
            "Did not find all crates.io hashes in Cargo.lock. Hashes for e.g. {} are missing.\n\
             This is probably a bug.",
            missing_hashes.iter().take(10).join(", ")
        );
    }
    Ok(hashes_with_shortened_ids)
}

/// Some info about the crate2nix invocation.
#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct GenerateInfo {
    /// The version of this `crate2nix` instance.
    pub crate2nix_version: String,
    /// The arguments that were passed to `crate2nix`.
    pub crate2nix_arguments: Vec<String>,
    /// The store path of the Nix library of this crate2nix (the directory
    /// with `lib.nix`), if it was built with Nix (`CRATE2NIX_LIB` at compile
    /// time). A `Cargo.nix` that doesn't embed the library uses it by
    /// default.
    #[serde(default)]
    pub crate2nix_lib: Option<String>,
    /// The published source of this crate2nix, if known. A `Cargo.nix` that
    /// doesn't embed the library fetches it from there by default, if it
    /// isn't in the store.
    #[serde(default)]
    pub crate2nix_source: Option<Crate2nixSource>,
}

/// A commit of <https://github.com/nix-community/crate2nix>.
#[derive(Debug, Deserialize, Serialize, Clone, PartialEq, Eq)]
pub struct Crate2nixSource {
    /// The full commit hash.
    pub rev: String,
    /// The NAR hash of the source tree (`sha256-...`).
    pub nar_hash: String,
}

impl Crate2nixSource {
    /// From `CRATE2NIX_SOURCE_REV` and `CRATE2NIX_SOURCE_NAR_HASH` in the
    /// environment, which the wrapper of a crate2nix built by its flake sets.
    /// Not at compile time, so that a new commit doesn't compile crate2nix
    /// again.
    fn from_env() -> Option<Self> {
        Self::new(
            env::var("CRATE2NIX_SOURCE_REV").ok()?,
            env::var("CRATE2NIX_SOURCE_NAR_HASH").ok()?,
        )
    }

    /// `None` if `rev` isn't a full commit hash or `nar_hash` isn't an SRI
    /// hash with SHA-256.
    pub fn new(rev: String, nar_hash: String) -> Option<Self> {
        let valid_rev = rev.len() == 40 && rev.chars().all(|c| c.is_ascii_hexdigit());
        let valid_hash = nar_hash.strip_prefix("sha256-").map_or(false, |hash| {
            hash.len() == 44
                && hash
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || "+/=".contains(c))
        });
        if valid_rev && valid_hash {
            Some(Crate2nixSource { rev, nar_hash })
        } else {
            None
        }
    }
}

#[test]
fn crate2nix_source_is_validated() {
    let rev = "0123456789abcdef0123456789abcdef01234567".to_string();
    let hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=".to_string();
    assert!(Crate2nixSource::new(rev.clone(), hash.clone()).is_some());
    assert_eq!(Crate2nixSource::new("master".to_string(), hash), None);
    assert_eq!(Crate2nixSource::new(rev, "sha256-\"".to_string()), None);
}

impl Default for GenerateInfo {
    fn default() -> GenerateInfo {
        GenerateInfo {
            crate2nix_version: env!("CARGO_PKG_VERSION").to_string(),
            crate2nix_arguments: env::args().skip(1).collect(),
            crate2nix_lib: option_env!("CRATE2NIX_LIB").map(str::to_string),
            crate2nix_source: Crate2nixSource::from_env(),
        }
    }
}

/// Configuration for the default.nix generation.
#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct GenerateConfig {
    /// The path to `Cargo.toml`.
    pub cargo_toml: Vec<PathBuf>,
    /// Whether to inspect `Cargo.lock` for checksums so that we do not need to prefetch them.
    pub use_cargo_lock_checksums: bool,
    /// The path of the generated `Cargo.nix` file.
    pub output: PathBuf,
    /// The path of the `crate-hashes.json` file which is used to look up hashes and/or store
    /// prefetched hashes at.
    pub crate_hashes_json: PathBuf,
    /// The path of the `registry-hashes.json` file which is used to look up hashes and/or store
    /// prefetched hashes at.
    pub registry_hashes_json: PathBuf,
    /// The nix expression for the nixpkgs path to use.
    pub nixpkgs_path: String,
    /// Additional arguments to pass to `cargo metadata`.
    pub other_metadata_options: Vec<String>,
    /// Whether to read a `crate-hashes.json` file.
    pub read_crate_hashes: bool,
    /// Whether to forward package metadata that is not needed for building
    /// (`description`, `license`, `repository`, `homepage`) into the output, e.g. for SBOM generators.
    #[serde(default)]
    pub crate_metadata: bool,
    /// The settings of `crate2nix generate`, e.g. as given with `-c`. If `None`,
    /// `crate2nix-generate.json` (or the deprecated `crate2nix.json`) next to
    /// `crate_hashes_json`.
    #[serde(skip)]
    pub generate_json: Option<PathBuf>,
    /// Whether `Cargo.nix` embeds crate2nix's Nix library (the default).
    /// Without, it takes the library as its argument `crate2nixLib`
    /// (`crate2nixLib.cargoNixLib`).
    #[serde(default = "default_true")]
    pub embed_lib: bool,
    /// Whether a `Cargo.nix` that doesn't embed crate2nix's library gets the
    /// store path of this crate2nix's library (if it was built with Nix) as
    /// the default of `crate2nixLib`. Off for files kept in a repository, so
    /// that they don't depend on the crate2nix build.
    #[serde(default = "default_true")]
    pub crate2nix_lib_default: bool,
    /// The directory of crate2nix's Nix library (with `lib.nix`) as a Nix
    /// path relative to `output` (see [`render::check_nix_path`]). If set, a
    /// `Cargo.nix` that doesn't embed the library uses it as the default of
    /// `crate2nixLib`, instead of the store path.
    #[serde(default)]
    pub crate2nix_lib_path: Option<String>,
    /// Whether to pass `--locked` to `cargo metadata` (the default).
    #[serde(default = "default_true")]
    pub locked: bool,
}

fn default_true() -> bool {
    true
}
