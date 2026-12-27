//! Resolve dependencies and other data for CrateDerivation.

use anyhow::format_err;
use anyhow::Error;
use cargo_metadata::Node;
use cargo_metadata::Package;
use cargo_metadata::PackageId;
use cargo_metadata::{Dependency, Source};
use cargo_metadata::{DependencyKind, Target, TargetKind};
use cargo_platform::Platform;
use pathdiff::diff_paths;
use semver::Version;
use serde::Deserialize;
use serde::Serialize;
use serde_json::to_string_pretty;
use std::collections::HashMap;
use std::convert::Into;
use std::path::{Path, PathBuf};

use crate::metadata::IndexedMetadata;
#[cfg(test)]
use crate::test;
use crate::GenerateConfig;
use itertools::Itertools;
use std::{collections::btree_map::BTreeMap, fmt::Display};
use url::Url;

/// All data necessary for creating a derivation for a crate.
#[derive(Debug, Deserialize, Serialize)]
pub struct CrateDerivation {
    pub package_id: PackageId,
    pub crate_name: String,
    pub edition: String,
    pub authors: Vec<String>,
    /// The description of the crate, as declared in its `Cargo.toml`.
    pub description: Option<String>,
    /// The SPDX license expression of the crate, as declared in its `Cargo.toml`.
    pub license: Option<String>,
    /// The URL of the crate's source repository, as declared in its `Cargo.toml`.
    pub repository: Option<String>,
    /// The URL of the crate's homepage, as declared in its `Cargo.toml`.
    pub homepage: Option<String>,
    pub version: Version,
    /// The name of a native library the package is linking to.
    pub links: Option<String>,
    /// The `readme` field as `cargo metadata` reports it (usually relative to the crate root).
    pub readme: Option<String>,
    pub source: ResolvedSource,
    /// For git sources: the directory of the crate relative to the root of its
    /// git repository (e.g. `crates/foo`), if it could be determined from the
    /// cargo checkout. `None` for all other sources, and for git sources whose
    /// checkout location is unknown (e.g. vendored sources).
    pub git_subdirectory: Option<String>,
    /// The crate types of the lib targets of this crate, e.g. "lib", "dylib", "rlib", ...
    pub lib_crate_types: Vec<String>,
    pub dependencies: Vec<ResolvedDependency>,
    pub build_dependencies: Vec<ResolvedDependency>,
    pub dev_dependencies: Vec<ResolvedDependency>,
    /// Feature rules. Which feature (key) enables which other features (values).
    pub features: BTreeMap<String, Vec<String>>,
    /// The resolved features for this crate for a default build as returned by cargo.
    pub resolved_default_features: Vec<String>,
    /// The build target for the custom build script.
    pub build: Option<BuildTarget>,
    /// The build target for the library.
    pub lib: Option<BuildTarget>,
    pub binaries: Vec<BuildTarget>,
    /// The integration tests (`tests/`, `[[test]]`) of a workspace member, as
    /// `cargo metadata` lists them; empty for other crates.
    pub test_targets: Vec<BuildTarget>,
    /// The root source files of all targets of a workspace member (library,
    /// binaries, build script, tests, examples, benchmarks), as `cargo
    /// metadata` lists them and `cargo fmt` formats them, relative to the
    /// crate's directory, for the `fmt` check; empty for other crates.
    pub source_roots: Vec<PathBuf>,
    /// Whether buildRustCrate builds the unit tests of a library for this
    /// workspace member: whether it has a library target (as `lib`) or
    /// `src/lib.rs`; `None` for other crates.
    pub has_lib: Option<bool>,
    /// The names of the integration test executables that buildRustCrate
    /// builds for this workspace member, from the files in `tests/`
    /// (`tests/<name>.rs`, `tests/<name>/main.rs`), whatever Cargo.toml
    /// says; empty for other crates.
    pub integration_test_names: Vec<String>,
    /// The examples of a workspace member (`examples/`, `[[example]]`), as
    /// `cargo metadata` lists them, with their crate types; empty for other
    /// crates.
    pub examples: Vec<BuildTarget>,
    /// The benchmarks of a workspace member (`benches/`, `[[bench]]`), as
    /// `cargo metadata` lists them, with `harness` from `Cargo.toml`; empty
    /// for other crates.
    pub benches: Vec<BuildTarget>,
    pub proc_macro: bool,
    /// This derivation builds the root crate or a workspace member.
    pub is_root_or_workspace_member: bool,
    /// The `[lints]` table of a local crate (one without a source in
    /// `cargo metadata`), with `lints.workspace = true` resolved.
    pub lints: Option<toml::Table>,
}

impl CrateDerivation {
    pub fn resolve(
        config: &GenerateConfig,
        crate2nix_json: &crate::config::Config,
        metadata: &IndexedMetadata,
        package: &Package,
    ) -> Result<CrateDerivation, Error> {
        let resolved_dependencies = ResolvedDependencies::new(metadata, package)?;

        // Package metadata that is not needed for building (description, license,
        // repository, homepage) is only forwarded to the output when requested.
        let crate_metadata = |value: &Option<String>| {
            if config.crate_metadata {
                value.clone()
            } else {
                None
            }
        };

        let build_dependencies =
            resolved_dependencies.filtered_dependencies(|d| d.kind == DependencyKind::Build);

        let dependencies = resolved_dependencies.filtered_dependencies(|d| {
            d.kind == DependencyKind::Normal || d.kind == DependencyKind::Unknown
        });

        let is_root_or_workspace_member = metadata
            .root
            .iter()
            .chain(metadata.workspace_members.iter())
            .any(|pkg_id| *pkg_id == package.id);

        // Only for the crates whose tests run, as cargo resolves the
        // dev-dependencies only for them. Those of other crates would only
        // match packages that are also their normal or build dependencies.
        let dev_dependencies = if is_root_or_workspace_member {
            resolved_dependencies.filtered_dependencies(|d| d.kind == DependencyKind::Development)
        } else {
            vec![]
        };

        let package_path = package.manifest_path.parent().unwrap_or_else(|| {
            panic!(
                "WUUT? No parent directory of manifest at {}?",
                package.manifest_path.as_str()
            )
        });

        // This depends on the non-cananocalized package_path (without symlinks
        // resolved).
        //
        // A local crate (no cargo source) in the `crate2nix-sources` directory of
        // the out-of-tree sources: the root crate of a source, a member of a
        // workspace that a source is, or a path dependency in a source.
        let fetched = if package.source.is_none() {
            fetched_source_location(config, package_path.as_std_path(), crate2nix_json)
        } else {
            None
        };

        let (configured_source, fetched_subdirectory) = if let Some(fetched) = fetched {
            (Some(fetched.source), fetched.subdirectory)
        } else if is_root_or_workspace_member {
            // In the resolved data, we don't have the link to the workspace member
            // name anymore. So we need to extract it from the path.
            let configured_source = package_path
                .file_name()
                .and_then(|file_name| crate2nix_json.sources.get(file_name).cloned());

            // Crates outside of crate2nix-sources (e.g. of `-f ./Cargo.toml`)
            // are local, as expected.
            if configured_source.is_none()
                && !crate2nix_json.sources.is_empty()
                && fetched_sources_dir(config, package_path.as_std_path()).is_some()
            {
                eprintln!(
                    "warning: Could not find configured source for workspace member {:?}",
                    package_path
                );
            }

            (configured_source, None)
        } else {
            (None, None)
        };

        let source = if let Some(configured) = configured_source {
            let mut source: ResolvedSource = configured.into();
            // Only `Nix` sources record their subdirectory in the source:
            // `Git` sources use `git_subdirectory`, below.
            if let ResolvedSource::Nix(nix) = &mut source {
                nix.subdirectory = fetched_subdirectory.clone();
            }
            source
        } else {
            ResolvedSource::new(config, package, package_path)?
        };

        // cargo applies `[lints]` only to the crates without a source: those
        // of the workspace and path dependencies.
        let lints = if package.source.is_none() {
            crate::lints::read_lints(package.manifest_path.as_std_path())
        } else {
            None
        };

        let git_subdirectory = match (&source, &package.source) {
            (ResolvedSource::Git(_), Some(cargo_source)) => {
                git_checkout_subdirectory(package_path.as_std_path(), cargo_source)
                    .or_else(|| vendored_git_subdirectory(package_path.as_std_path()))
            }
            (ResolvedSource::Git(_), None) => fetched_subdirectory,
            _ => None,
        };

        let package_path = package_path.canonicalize().map_err(|e| {
            format_err!(
                "while canonicalizing crate path path {}: {}",
                package_path.as_str(),
                e
            )
        })?;

        let lib = package
            .targets
            .iter()
            .find(|t| {
                t.kind.iter().any(|k| {
                    matches!(
                        k,
                        TargetKind::Lib
                            | TargetKind::CDyLib
                            | TargetKind::DyLib
                            | TargetKind::RLib
                            | TargetKind::ProcMacro
                    )
                })
            })
            .and_then(|target| BuildTarget::new(target, &package_path).ok());

        let build = package
            .targets
            .iter()
            .find(|t| t.kind.contains(&TargetKind::CustomBuild))
            .and_then(|target| BuildTarget::new(target, &package_path).ok());

        let proc_macro = package
            .targets
            .iter()
            .any(|t| t.kind.contains(&TargetKind::ProcMacro));

        let binaries = package
            .targets
            .iter()
            .filter_map(|t| {
                if t.kind.contains(&TargetKind::Bin) {
                    BuildTarget::new(t, &package_path).ok()
                } else {
                    None
                }
            })
            .collect();

        // Only for the crates whose tests run: Cargo.nix stays small, and
        // crate2nix knows the test targets without building.
        let member_targets = |what: &str, attr: &str, select: &dyn Fn(&Target) -> bool| {
            if !is_root_or_workspace_member {
                return vec![];
            }
            package
                .targets
                .iter()
                .filter(|t| select(t))
                .filter_map(|t| match BuildTarget::new(t, &package_path) {
                    Ok(target) => Some(target),
                    Err(e) => {
                        eprintln!(
                            "warning: leaving the {}target `{}` of `{}` out of `{}`: {}",
                            what, t.name, package.name, attr, e
                        );
                        None
                    }
                })
                .sorted_by(|a, b| a.name.cmp(&b.name))
                .collect::<Vec<_>>()
        };
        // `test = false`: `cargo test` doesn't run it either.
        let test_targets = member_targets("test ", "testTargets", &|t| {
            t.kind.contains(&TargetKind::Test) && t.test
        });
        let examples = member_targets("example ", "examples", &|t| {
            t.kind.contains(&TargetKind::Example)
        });
        let benches = member_targets("bench ", "benches", &|t| {
            t.kind.contains(&TargetKind::Bench)
        });
        // `cargo metadata` doesn't report `harness`: from Cargo.toml.
        let (test_targets, benches) = if test_targets.is_empty() && benches.is_empty() {
            (test_targets, benches)
        } else {
            let manifest = manifest_for_harness(package.manifest_path.as_std_path());
            (
                with_harness_from(&manifest, "test", test_targets),
                with_harness_from(&manifest, "bench", benches),
            )
        };
        let source_roots = member_targets("", "sourceRoots", &|_| true)
            .into_iter()
            .map(|t| t.src_path)
            .sorted()
            .dedup()
            .collect();

        // As buildRustCrate: the library's file (`libPath`, see the
        // template) or `src/lib.rs`.
        let has_lib = is_root_or_workspace_member
            .then(|| lib.is_some() || package_path.join("src/lib.rs").exists());
        let integration_test_names = if is_root_or_workspace_member {
            integration_test_names(&package_path.join("tests"))
        } else {
            vec![]
        };

        Ok(CrateDerivation {
            crate_name: package.name.to_string(),
            edition: package.edition.to_string(),
            authors: package.authors.clone(),
            description: crate_metadata(&package.description),
            license: crate_metadata(&package.license),
            repository: crate_metadata(&package.repository),
            homepage: crate_metadata(&package.homepage),
            package_id: package.id.clone(),
            git_subdirectory,
            version: package.version.clone(),
            links: package.links.clone(),
            readme: package.readme.as_ref().map(|readme| readme.to_string()),
            source,
            features: package
                .features
                .iter()
                .map(|(name, feature_list)| (name.clone(), feature_list.clone()))
                .collect(),
            resolved_default_features: metadata
                .nodes_by_id
                .get(&package.id)
                .map(|n| n.features.iter().map(|f| f.to_string()).collect())
                .unwrap_or_default(),
            lib_crate_types: package
                .targets
                .iter()
                .filter(|target| {
                    target
                        .kind
                        .iter()
                        .any(|kind| kind.to_string().ends_with("lib"))
                })
                .flat_map(|target| target.crate_types.iter())
                .map(|crate_type| crate_type.to_string())
                .unique()
                .collect(),
            dependencies,
            build_dependencies,
            dev_dependencies,
            build,
            lib,
            proc_macro,
            binaries,
            test_targets,
            source_roots,
            has_lib,
            integration_test_names,
            examples,
            benches,
            is_root_or_workspace_member,
            lints,
        })
    }
}

/// The `crate2nix-sources` directory next to `crate2nix-generate.json` if
/// `path` is in it (with the symlinks of the directory not resolved).
pub(crate) fn fetched_sources_dir<'a>(config: &GenerateConfig, path: &'a Path) -> Option<&'a Path> {
    let project_dir = match &config.generate_json {
        Some(generate_json) => generate_json.parent()?.to_path_buf(),
        None => config.crate_hashes_json.parent()?.to_path_buf(),
    };
    let project_dir = if project_dir.as_os_str().is_empty() {
        Path::new(".").canonicalize().ok()?
    } else {
        project_dir.canonicalize().ok()?
    };
    path.ancestors().find(|dir| {
        dir.file_name() == Some(std::ffi::OsStr::new(crate::sources::FETCHED_SOURCES))
            && dir
                .parent()
                .and_then(|parent| parent.canonicalize().ok())
                .is_some_and(|parent| parent == project_dir)
    })
}

/// A crate in the `crate2nix-sources` directory, in which crate2nix links the
/// out-of-tree sources of `crate2nix-generate.json` by their names.
struct FetchedLocation {
    /// The source that the crate is in.
    source: crate::config::Source,
    /// The directory of the crate relative to the root of the source; `None`
    /// at the root.
    subdirectory: Option<String>,
}

/// The source of `crate2nix-generate.json` that contains `package_path`, a
/// path in the `crate2nix-sources` directory next to it (with the symlinks of
/// the directory not resolved), e.g. `<dir>/crate2nix-sources/iroh/iroh-net`
/// for the member `iroh-net` of the workspace of the source `iroh`.
fn fetched_source_location(
    config: &GenerateConfig,
    package_path: &Path,
    crate2nix_json: &crate::config::Config,
) -> Option<FetchedLocation> {
    if crate2nix_json.sources.is_empty() {
        return None;
    }
    let sources_dir = fetched_sources_dir(config, package_path)?;
    let mut components = package_path.strip_prefix(sources_dir).ok()?.components();
    let name = components.next()?.as_os_str().to_str()?;
    let source = crate2nix_json.sources.get(name)?.clone();
    let subdirectory = components.as_path().to_str()?.to_string();
    if subdirectory.is_empty() {
        return Some(FetchedLocation {
            source,
            subdirectory: None,
        });
    }
    match source {
        crate::config::Source::Git { .. } | crate::config::Source::Nix { .. } => {
            Some(FetchedLocation {
                source,
                subdirectory: Some(subdirectory),
            })
        }
        // Their archive has a single crate at the root.
        _ => None,
    }
}

/// Returns the directory of a git dependency relative to the root of its
/// repository, e.g. `crates/foo` for a crate in a subdirectory.
///
/// Cargo checks out git dependencies into
/// `$CARGO_HOME/git/checkouts/<ident>/<short commit>/` and marks a complete
/// checkout with a `.cargo-ok` file. We look for the closest ancestor of the
/// crate directory that is such a checkout of the commit from the package's
/// source. Returns `None` if there is none, e.g. for vendored sources.
fn git_checkout_subdirectory(package_path: &Path, source: &Source) -> Option<String> {
    let commit = source.repr.rsplit_once('#')?.1;
    package_path
        .ancestors()
        .find(|dir| {
            let is_commit_dir = dir
                .file_name()
                .and_then(|name| name.to_str())
                .is_some_and(|name| name.len() >= 7 && commit.starts_with(name));
            is_commit_dir && dir.join(".cargo-ok").is_file() && dir.join(".git").exists()
        })
        .and_then(|checkout_root| package_path.strip_prefix(checkout_root).ok())
        .map(|subdir| {
            let subdir = subdir.to_string_lossy().to_string();
            if subdir.is_empty() {
                ".".to_string()
            } else {
                subdir
            }
        })
}

/// The name of the file in which `tools.nix` (`generatedCargoNix`) records
/// the directory of a vendored git dependency in its repository, as
/// `git_checkout_subdirectory` returns it for a cargo checkout.
pub const VENDORED_GIT_SUBDIRECTORY_FILE: &str = ".crate2nix-git-subdirectory";

/// Returns the directory of a vendored git dependency relative to the root
/// of its repository, as recorded in `VENDORED_GIT_SUBDIRECTORY_FILE` in
/// the crate's directory. `None` if there is no such file or it does not
/// hold a relative path within the repository.
///
/// This is the fallback for every git dependency outside of a cargo
/// checkout, not only for those that `tools.nix` vendored: e.g. for
/// `cargo vendor` output, the file could come from the crate's repository.
/// It is only used as the directory that `buildRustCrate` changes into
/// within the fetched repository, so it is only accepted as a relative
/// path without `..`, which stays inside the repository.
fn vendored_git_subdirectory(package_path: &Path) -> Option<String> {
    let content =
        std::fs::read_to_string(package_path.join(VENDORED_GIT_SUBDIRECTORY_FILE)).ok()?;
    let subdir = content.trim().trim_end_matches('/');
    if subdir.is_empty() || subdir == "." {
        return Some(".".to_string());
    }
    let is_relative_within = Path::new(subdir)
        .components()
        .all(|c| matches!(c, std::path::Component::Normal(_)));
    if is_relative_within {
        Some(subdir.to_string())
    } else {
        eprintln!(
            "warning: ignoring {} in {}: not a directory within the repository: {:?}",
            VENDORED_GIT_SUBDIRECTORY_FILE,
            package_path.display(),
            content
        );
        None
    }
}

#[test]
fn vendored_git_subdirectory_reads_marker() {
    let tmp = tempfile::tempdir().unwrap();
    let dir = tmp.path();
    assert_eq!(vendored_git_subdirectory(dir), None);

    let write = |content: &str| {
        std::fs::write(dir.join(VENDORED_GIT_SUBDIRECTORY_FILE), content).unwrap();
        vendored_git_subdirectory(dir)
    };
    assert_eq!(write("crates/lib1\n"), Some("crates/lib1".to_string()));
    assert_eq!(write("lib1/"), Some("lib1".to_string()));
    assert_eq!(write(""), Some(".".to_string()));
    assert_eq!(write("."), Some(".".to_string()));
    assert_eq!(write("../outside"), None);
    assert_eq!(write("/abs/path"), None);
}

#[test]
fn git_checkout_subdirectory_finds_crate_in_checkout() {
    let commit = "f8ad2b98ff0eb5fea4962f55e3ced5b0b5afe973";
    let source = Source {
        repr: format!("git+https://github.com/kolloch/with_sub_crates.git?rev={commit}#{commit}"),
    };
    let tmp = tempfile::tempdir().unwrap();
    let checkout = tmp.path().join("checkouts/with_sub_crates-0123/f8ad2b9");
    let crate_dir = checkout.join("crates/lib1");
    std::fs::create_dir_all(&crate_dir).unwrap();

    // Not a complete checkout yet.
    assert_eq!(git_checkout_subdirectory(&crate_dir, &source), None);

    std::fs::create_dir_all(checkout.join(".git")).unwrap();
    std::fs::write(checkout.join(".cargo-ok"), "").unwrap();
    assert_eq!(
        git_checkout_subdirectory(&crate_dir, &source),
        Some("crates/lib1".to_string())
    );
    assert_eq!(
        git_checkout_subdirectory(&checkout, &source),
        Some(".".to_string())
    );

    // A checkout of another commit.
    let other = Source {
        repr: "git+https://github.com/kolloch/with_sub_crates.git#0000000000000000000000000000000000000000".to_string(),
    };
    assert_eq!(git_checkout_subdirectory(&crate_dir, &other), None);
}

#[test]
pub fn minimal_resolve() {
    use cargo_metadata::{Metadata, Resolve};

    let config = test::generate_config();

    let package = test::package("main", "1.2.3");
    let node = test::node(&package.id.repr);

    let mut resolve: Resolve = test::empty_resolve();
    resolve.root = Some(package.id.clone());
    resolve.nodes = vec![node];

    let mut metadata: Metadata = test::empty_metadata();
    metadata.workspace_members = vec![package.id.clone()];
    metadata.packages = vec![package.clone()];
    metadata.resolve = Some(resolve);

    let indexed = IndexedMetadata::new_from(metadata).unwrap();

    println!("indexed: {:#?}", indexed);

    let root_package = &indexed.root_package().expect("root package");
    let crate_derivation = CrateDerivation::resolve(
        &config,
        &crate::config::Config::default(),
        &indexed,
        root_package,
    )
    .unwrap();

    println!("crate_derivation: {:#?}", crate_derivation);

    assert_eq!(crate_derivation.crate_name, "main");
    assert_eq!(
        crate_derivation.version,
        semver::Version::parse("1.2.3").unwrap()
    );
    assert!(crate_derivation.is_root_or_workspace_member);
    let empty: Vec<String> = vec![];
    assert_eq!(crate_derivation.lib_crate_types, empty);

    package.close().unwrap();
}

#[test]
pub fn configured_source_is_used_instead_of_local_directory() {
    use std::convert::TryInto;
    use std::str::FromStr;

    let mut env = test::MetadataEnv::default();
    let config = test::generate_config();

    // crate2nix creates a "virtual" workspace which consists of symlinks to the member sources.
    // The symlinks use the source names and this is how we detect that we use a workspace member
    // source.
    // By simulating this layout, we ensure that we do not canonicalize paths at the "wrong"
    // moment.
    let simulated_store_path = env.temp_dir();
    std::fs::File::create(simulated_store_path.join("Cargo.toml")).expect("File creation failed");
    let workspace_with_symlink = env.temp_dir();
    std::os::unix::fs::symlink(
        &simulated_store_path,
        workspace_with_symlink.join("some_crate"),
    )
    .expect("could not create symlink");
    let manifest_path = workspace_with_symlink.join("some_crate").join("Cargo.toml");

    let mut main = env.add_package_and_node("main");
    main.update_package(|p| p.manifest_path = manifest_path.try_into().unwrap());
    main.make_root();

    let indexed = env.indexed_metadata();

    let root_package = &indexed.root_package().expect("root package");

    let mut crate2nix_json = crate::config::Config::default();
    let source = crate::config::Source::CratesIo {
        name: "some_crate".to_string(),
        version: semver::Version::from_str("1.2.3").unwrap(),
        sha256: "123".to_string(),
    };
    crate2nix_json.upsert_source(None, source);
    let crate_derivation =
        CrateDerivation::resolve(&config, &crate2nix_json, &indexed, root_package).unwrap();

    println!("crate_derivation: {:#?}", crate_derivation);

    assert!(crate_derivation.is_root_or_workspace_member);
    assert_eq!(
        crate_derivation.source,
        ResolvedSource::CratesIo(CratesIoSource {
            name: "some_crate".to_string(),
            version: semver::Version::from_str("1.2.3").unwrap(),
            sha256: Some("123".to_string()),
        })
    );

    env.close();
}

#[test]
pub fn crates_in_fetched_sources_use_the_configured_source() {
    use std::convert::TryInto;

    let mut env = test::MetadataEnv::default();
    let mut config = test::generate_config();

    // crate2nix links each source of crate2nix-generate.json by its name in
    // the crate2nix-sources directory next to it: the crates of a workspace
    // in a source are in subdirectories of the link.
    let project_dir = env.temp_dir();
    config.generate_json = Some(project_dir.join("crate2nix-generate.json"));
    let fetched_dir = project_dir.join(crate::sources::FETCHED_SOURCES);
    std::fs::create_dir(&fetched_dir).unwrap();
    let mut crate2nix_json = crate::config::Config::default();
    for (name, subdirectory) in [("git", None), ("nix", Some("rust"))] {
        let simulated_store_path = env.temp_dir();
        for dir in ["rust", "rust/member", "common"] {
            std::fs::create_dir_all(simulated_store_path.join(dir)).unwrap();
        }
        std::os::unix::fs::symlink(&simulated_store_path, fetched_dir.join(name)).unwrap();
        let source = if name == "git" {
            crate::config::Source::Git {
                url: "https://example.com/git.git".parse().unwrap(),
                rev: "abc".to_string(),
                sha256: "123".to_string(),
                subdirectory: subdirectory.map(String::from),
            }
        } else {
            crate::config::Source::Nix {
                file: crate::config::NixFile::Import("./nix.nix".to_string()),
                attr: None,
                subdirectory: subdirectory.map(String::from),
            }
        };
        crate2nix_json.upsert_source(Some(name.to_string()), source);
    }
    let own_dir = env.temp_dir();

    let mut add = |name: &str, dir: PathBuf, root: bool| {
        let manifest_path = dir.join("Cargo.toml");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::File::create(&manifest_path).unwrap();
        let mut package = env.add_package_and_node(name);
        package.update_package(|p| p.manifest_path = manifest_path.try_into().unwrap());
        if root {
            package.make_root();
        }
    };
    add("git_root", fetched_dir.join("git"), true);
    add("git_member", fetched_dir.join("git/rust/member"), false);
    add("nix_root", fetched_dir.join("nix/rust"), false);
    add("nix_member", fetched_dir.join("nix/rust/member"), false);
    add("nix_path_dep", fetched_dir.join("nix/common"), false);
    add("own", own_dir.clone(), false);

    let indexed = env.indexed_metadata();
    let resolve = |name: &str| {
        let package = indexed
            .pkgs_by_id
            .values()
            .find(|p| p.name.as_str() == name)
            .unwrap();
        CrateDerivation::resolve(&config, &crate2nix_json, &indexed, package).unwrap()
    };

    let git_root = resolve("git_root");
    assert!(matches!(git_root.source, ResolvedSource::Git(_)));
    // As before: buildRustCrate searches the repository for the crate.
    assert_eq!(git_root.git_subdirectory, None);

    let git_member = resolve("git_member");
    assert!(matches!(git_member.source, ResolvedSource::Git(_)));
    assert_eq!(git_member.git_subdirectory.as_deref(), Some("rust/member"));

    for (name, subdirectory) in [
        ("nix_root", "rust"),
        ("nix_member", "rust/member"),
        ("nix_path_dep", "common"),
    ] {
        match resolve(name).source {
            ResolvedSource::Nix(nix) => {
                assert_eq!(nix.subdirectory.as_deref(), Some(subdirectory), "{}", name)
            }
            other => panic!("{}: unexpected source {:?}", name, other),
        }
    }

    // Crates outside crate2nix-sources stay local.
    assert!(matches!(
        resolve("own").source,
        ResolvedSource::LocalDirectory(_)
    ));

    env.close();
}

#[test]
pub fn double_crate_with_rename() {
    let mut env = test::MetadataEnv::default();
    let config = test::generate_config();

    let mut main = env.add_package_and_node("main");
    main.make_root();
    main.add_dependency("futures")
        .version_and_package_id("0.1.0")
        .update_package_dep(|d| d.rename = Some("futures01".to_string()))
        .update_node_dep(|n| n.name = "futures01".to_string());
    main.add_dependency("futures")
        .version_and_package_id("0.3.0")
        .update_package_dep(|d| {
            d.uses_default_features = false;
            d.features = vec!["compat".to_string()];
        });

    let indexed = env.indexed_metadata();

    let root_package = &indexed.root_package().expect("root package");

    let crate_derivation = CrateDerivation::resolve(
        &config,
        &crate::config::Config::default(),
        &indexed,
        root_package,
    )
    .unwrap();

    println!("crate_derivation: {:#?}", crate_derivation);

    assert_eq!(crate_derivation.dependencies.len(), 2);

    env.close();
}

#[test]
pub fn dev_dependencies_only_for_root_and_workspace_members() {
    use cargo_metadata::DependencyKind;

    let mut env = test::MetadataEnv::default();
    let config = test::generate_config();

    // Two workspace members.
    let mut member = env.add_package_and_node("member");
    member.make_root();
    member
        .add_dependency("member_tester")
        .update_package_dep(|d| d.kind = DependencyKind::Development);

    let mut main = env.add_package_and_node("main");
    main.make_root();
    main.add_dependency("tester")
        .update_package_dep(|d| d.kind = DependencyKind::Development);
    {
        let mut lib = main.add_dependency("lib");
        // `helper` is a normal and a dev-dependency of `lib`, in its manifest
        // twice, but resolved once.
        lib.update_package_and_node(|lib| {
            lib.add_dependency("helper");
            lib.update_package(|p| {
                let mut dev = p.dependencies[0].clone();
                dev.kind = DependencyKind::Development;
                p.dependencies.push(dev);
            });
        });
    }

    let indexed = env.indexed_metadata();
    let resolve = |package| {
        CrateDerivation::resolve(
            &config,
            &crate::config::Config::default(),
            &indexed,
            package,
        )
        .unwrap()
    };

    // With several members, there is no root crate, as in a virtual
    // workspace.
    assert_eq!(indexed.root, None);
    let main = resolve(
        indexed
            .pkgs_by_id
            .values()
            .find(|p| p.name == "main")
            .unwrap(),
    );
    assert!(main.is_root_or_workspace_member);
    assert_eq!(
        main.dev_dependencies
            .iter()
            .map(|d| d.name.as_str())
            .collect::<Vec<_>>(),
        vec!["tester"]
    );

    let member = indexed
        .pkgs_by_id
        .values()
        .find(|p| p.name == "member")
        .unwrap();
    let member = resolve(member);
    assert!(member.is_root_or_workspace_member);
    assert_eq!(
        member
            .dev_dependencies
            .iter()
            .map(|d| d.name.as_str())
            .collect::<Vec<_>>(),
        vec!["member_tester"]
    );

    let lib = indexed
        .pkgs_by_id
        .values()
        .find(|p| p.name == "lib")
        .unwrap();
    let lib = resolve(lib);
    assert!(!lib.is_root_or_workspace_member);
    assert_eq!(
        lib.dependencies
            .iter()
            .map(|d| d.name.as_str())
            .collect::<Vec<_>>(),
        vec!["helper"]
    );
    assert!(lib.dev_dependencies.is_empty());

    env.close();
}

#[test]
pub fn crate_metadata_is_only_forwarded_when_requested() {
    let mut env = test::MetadataEnv::default();

    let mut main = env.add_package_and_node("main");
    main.make_root();
    main.update_package(|p| {
        p.description = Some("The main crate".to_string());
        p.license = Some("MIT OR Apache-2.0".to_string());
        p.repository = Some("https://example.com/main.git".to_string());
        p.homepage = Some("https://example.com/main".to_string());
    });

    let indexed = env.indexed_metadata();
    let root_package = &indexed.root_package().expect("root package");
    let resolve = |crate_metadata: bool| {
        let config = crate::GenerateConfig {
            crate_metadata,
            generate_json: None,
            embed_lib: true,
            crate2nix_lib_default: true,
            crate2nix_lib_path: None,
            ..test::generate_config()
        };
        CrateDerivation::resolve(
            &config,
            &crate::config::Config::default(),
            &indexed,
            root_package,
        )
        .unwrap()
    };

    let without = resolve(false);
    assert_eq!(without.description, None);
    assert_eq!(without.license, None);
    assert_eq!(without.repository, None);
    assert_eq!(without.homepage, None);

    let with = resolve(true);
    assert_eq!(with.description.as_deref(), Some("The main crate"));
    assert_eq!(with.license.as_deref(), Some("MIT OR Apache-2.0"));
    assert_eq!(
        with.repository.as_deref(),
        Some("https://example.com/main.git")
    );
    assert_eq!(with.homepage.as_deref(), Some("https://example.com/main"));

    env.close();
}

/// A build target of a crate.
#[derive(Debug, Deserialize, Serialize)]
pub struct BuildTarget {
    /// The name of the build target.
    pub name: String,
    /// The relative path of the target source file.
    pub src_path: PathBuf,
    /// The crate's features that need to be enabled for this target to be compiled.
    /// Otherwise, this target is ignored.
    pub required_features: Vec<String>,
    /// Whether the target's documentation tests are run, like with
    /// `cargo test --doc` (`doctest` in `Cargo.toml`, only for libraries).
    #[serde(default = "default_true")]
    pub doctest: bool,
    /// The crate types of the target as `cargo metadata` lists them, e.g.
    /// `["bin"]` for an example, `["cdylib"]` for an example that is a
    /// library.
    #[serde(default)]
    pub crate_types: Vec<String>,
    /// Whether the target uses libtest's harness (`harness` in `Cargo.toml`,
    /// which `cargo metadata` doesn't report; only read for integration tests
    /// and benchmarks).
    #[serde(default = "default_true")]
    pub harness: bool,
    /// Whether the target is documented, like with `cargo doc` (`doc` in
    /// `Cargo.toml`).
    #[serde(default = "default_true")]
    pub doc: bool,
}

fn default_true() -> bool {
    true
}

/// The manifest at `manifest_path`, to read `harness` from. Errors are
/// warnings and give an empty one: the targets are then built with the
/// harness.
fn manifest_for_harness(manifest_path: &Path) -> toml::Table {
    std::fs::read_to_string(manifest_path)
        .map_err(Error::from)
        .and_then(|content| toml::from_str::<toml::Table>(&content).map_err(Error::from))
        .unwrap_or_else(|e| {
            eprintln!(
                "warning: can't read `harness` of the tests and benchmarks from {}: {}",
                manifest_path.display(),
                e
            );
            Default::default()
        })
}

/// `targets` with `harness` as in the `[[<table>]]` entries (`test` or
/// `bench`) of `manifest`.
fn with_harness_from(
    manifest: &toml::Table,
    table: &str,
    targets: Vec<BuildTarget>,
) -> Vec<BuildTarget> {
    let without_harness = targets_without_harness(manifest, table);
    targets
        .into_iter()
        .map(|t| BuildTarget {
            harness: !without_harness.contains(&t.name),
            ..t
        })
        .collect()
}

/// The names of the `[[<table>]]` targets with `harness = false` in
/// `manifest`.
fn targets_without_harness(
    manifest: &toml::Table,
    table: &str,
) -> std::collections::BTreeSet<String> {
    manifest
        .get(table)
        .and_then(|t| t.as_array())
        .into_iter()
        .flatten()
        .filter(|t| t.get("harness").and_then(|h| h.as_bool()) == Some(false))
        .filter_map(|t| t.get("name").and_then(|n| n.as_str()).map(str::to_string))
        .collect()
}

/// The names of the integration test executables that buildRustCrate builds
/// from the files in `tests_dir`: `<name>.rs` and `<name>/main.rs` (with
/// `main.rs` itself named `main`), sorted.
fn integration_test_names(tests_dir: &Path) -> Vec<String> {
    // Not a symlink to a directory either, as `find tests -maxdepth 1`.
    if !std::fs::symlink_metadata(tests_dir).is_ok_and(|m| m.is_dir()) {
        return vec![];
    }
    let Ok(entries) = std::fs::read_dir(tests_dir) else {
        return vec![];
    };
    entries
        .filter_map(|e| e.ok())
        .filter_map(|e| {
            let path = e.path();
            let name = e.file_name().to_string_lossy().to_string();
            // As `find` without `-L`: not into symlinks to directories.
            let file_type = e.file_type().ok()?;
            if file_type.is_dir() {
                path.join("main.rs").is_file().then_some(name)
            } else {
                name.strip_suffix(".rs").map(str::to_string)
            }
        })
        .sorted()
        .dedup()
        .collect()
}

impl BuildTarget {
    pub fn new(target: &Target, package_path: impl AsRef<Path>) -> Result<BuildTarget, Error> {
        Ok(BuildTarget {
            name: target.name.clone(),
            src_path: target
                .src_path
                .canonicalize()?
                .strip_prefix(&package_path)?
                .to_path_buf(),
            required_features: target.required_features.clone(),
            doctest: target.doctest,
            crate_types: target.crate_types.iter().map(|t| t.to_string()).collect(),
            harness: true,
            doc: target.doc,
        })
    }
}

/// Specifies how to retrieve the source code.
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq, Hash)]
pub enum ResolvedSource {
    CratesIo(CratesIoSource),
    Registry(RegistrySource),
    Git(GitSource),
    LocalDirectory(LocalDirectorySource),
    Nix(NixSource),
}

impl From<crate::config::Source> for ResolvedSource {
    fn from(source: crate::config::Source) -> Self {
        match source {
            crate::config::Source::Git {
                url, rev, sha256, ..
            } => ResolvedSource::Git(GitSource {
                url,
                rev,
                r#ref: None,
                sha256: Some(sha256),
            }),
            crate::config::Source::CratesIo {
                name,
                version,
                sha256,
            } => ResolvedSource::CratesIo(CratesIoSource {
                name,
                version,
                sha256: Some(sha256),
            }),
            crate::config::Source::Registry {
                name,
                version,
                sha256,
                registry,
            } => ResolvedSource::Registry(RegistrySource {
                name,
                version,
                sha256: Some(sha256),
                registry: registry.parse().unwrap(),
            }),
            crate::config::Source::Nix { file, attr, .. } => ResolvedSource::Nix(NixSource {
                file,
                attr,
                subdirectory: None,
            }),
        }
    }
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq, Hash)]
pub struct CratesIoSource {
    pub name: String,
    pub version: Version,
    pub sha256: Option<String>,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq, Hash)]
pub struct RegistrySource {
    pub registry: Url,
    pub name: String,
    pub version: Version,
    pub sha256: Option<String>,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq, Hash)]
pub struct GitSource {
    pub url: Url,
    pub rev: String,
    pub r#ref: Option<String>,
    pub sha256: Option<String>,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq, Hash)]
pub struct LocalDirectorySource {
    /// The directory relative to the directory of the generated file, e.g.
    /// `./.`, `./crates/foo` or `../foo`.
    path: PathBuf,
    /// The same directory as an argument for `localCratesSrc` in `Cargo.nix`:
    /// "" for the directory of the generated file, otherwise the relative
    /// path with a leading "/", e.g. "/crates/foo" or "/../foo".
    /// `None` if `path` is absolute.
    local_crates_src_path: Option<String>,
    /// The directories of the other local crates inside this crate's
    /// directory, relative to it with a leading "/" (e.g. "/pallets/foo"),
    /// sorted. Only the outermost ones: a crate nested in a nested crate is
    /// left out. With `skipNestedCrates = true`, these directories are excluded
    /// from the crate's source.
    /// Filled by [`fill_nested_local_crates`].
    #[serde(default)]
    nested_crates: Vec<String>,
}

impl LocalDirectorySource {
    fn new(path: PathBuf) -> LocalDirectorySource {
        let local_crates_src_path = if path.is_absolute() {
            None
        } else {
            Some(
                path.components()
                    .filter(|c| *c != std::path::Component::CurDir)
                    .map(|c| format!("/{}", c.as_os_str().to_string_lossy()))
                    .collect(),
            )
        };
        LocalDirectorySource {
            path,
            local_crates_src_path,
            nested_crates: Vec::new(),
        }
    }

    /// The directories of the other local crates inside this crate's
    /// directory, see the field `nested_crates`.
    pub fn nested_crates(&self) -> &[String] {
        &self.nested_crates
    }

    /// The directory as an absolute path, `path` resolved against
    /// `output_dir` (the directory of the generated file) without `.` and
    /// `..`, for comparing the directories of local crates.
    fn absolute_path(&self, output_dir: &Path) -> PathBuf {
        use std::path::Component;
        let mut absolute = PathBuf::new();
        for component in output_dir.join(&self.path).components() {
            match component {
                Component::CurDir => {}
                Component::ParentDir => {
                    absolute.pop();
                }
                other => absolute.push(other),
            }
        }
        absolute
    }
}

/// Fills `nested_crates` of the local crates in `crates`: the directories of
/// the other local crates in `crates` inside their directories. `output_dir`
/// is the directory of the generated file, which the paths of local crates are
/// relative to.
///
/// Only crates in `crates` count, i.e. crates that are built from their own
/// source anyway, not every subdirectory with a `Cargo.toml` (e.g. test
/// fixtures or templates that a build script reads).
pub fn fill_nested_local_crates(crates: &mut [CrateDerivation], output_dir: &Path) {
    let mut sources: Vec<&mut LocalDirectorySource> = crates
        .iter_mut()
        .filter_map(|c| match &mut c.source {
            ResolvedSource::LocalDirectory(local) => Some(local),
            _ => None,
        })
        .collect();
    fill_nested_crates(&mut sources, output_dir);
}

/// Whether `outer.join(rest)` passes through a symbolic link below `outer`.
fn through_symlink(outer: &Path, rest: &Path) -> bool {
    let mut path = outer.to_path_buf();
    rest.components().any(|component| {
        path.push(component);
        std::fs::symlink_metadata(&path).is_ok_and(|m| m.file_type().is_symlink())
    })
}

fn fill_nested_crates(sources: &mut [&mut LocalDirectorySource], output_dir: &Path) {
    let dirs: Vec<PathBuf> = sources
        .iter()
        .map(|s| s.absolute_path(output_dir))
        .collect();
    let nested: Vec<Vec<String>> = dirs
        .iter()
        .map(|outer| {
            // The directories strictly inside `outer`, relative to it.
            let inside: Vec<&Path> = dirs
                .iter()
                .filter_map(|inner| inner.strip_prefix(outer).ok())
                .filter(|rest| !rest.as_os_str().is_empty())
                // Not those reached through a symbolic link inside `outer`:
                // the source filters only leave out directories, so a link
                // stays part of the source anyway.
                .filter(|rest| !through_symlink(outer, rest))
                .collect();
            inside
                .iter()
                // Only the outermost ones.
                .filter(|dir| {
                    !inside
                        .iter()
                        .any(|other| other != *dir && dir.starts_with(other))
                })
                .map(|dir| {
                    dir.components()
                        .map(|c| format!("/{}", c.as_os_str().to_string_lossy()))
                        .collect::<String>()
                })
                .sorted()
                .dedup()
                .collect()
        })
        .collect();
    for (source, nested) in sources.iter_mut().zip(nested) {
        source.nested_crates = nested;
    }
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq, Hash)]
pub struct NixSource {
    file: crate::config::NixFile,
    attr: Option<String>,
    /// The directory of the crate in the source, relative to its root, if it
    /// is not at the root: `workspace_member` in `Cargo.nix`.
    #[serde(skip_serializing_if = "Option::is_none")]
    subdirectory: Option<String>,
}

const GIT_SOURCE_PREFIX: &str = "git+";

impl ResolvedSource {
    pub fn new(
        config: &GenerateConfig,
        package: &Package,
        package_path: impl AsRef<Path>,
    ) -> Result<ResolvedSource, Error> {
        match package.source.as_ref() {
            Some(source) if source.is_crates_io() => {
                // Will sha256 will be filled later by prefetch_and_fill_crates_sha256.
                Ok(ResolvedSource::CratesIo(CratesIoSource {
                    name: package.name.to_string(),
                    version: package.version.clone(),
                    sha256: None,
                }))
            }
            Some(source) if source.repr.starts_with("sparse+") => {
                Ok(ResolvedSource::Registry(RegistrySource {
                    registry: source
                        .repr
                        .split_at("sparse+".len())
                        .1
                        .to_string()
                        .parse()
                        .unwrap(),
                    name: package.name.to_string(),
                    version: package.version.clone(),
                    sha256: None,
                }))
            }
            Some(source) => {
                ResolvedSource::git_or_local_directory(config, package, &package_path, source)
            }
            None => Ok(ResolvedSource::LocalDirectory(LocalDirectorySource::new(
                ResolvedSource::relative_directory(config, package_path)?,
            ))),
        }
    }

    fn git_or_local_directory(
        config: &GenerateConfig,
        package: &Package,
        package_path: &impl AsRef<Path>,
        source: &Source,
    ) -> Result<ResolvedSource, Error> {
        let source_string = source.to_string();
        if !source_string.starts_with(GIT_SOURCE_PREFIX) {
            return ResolvedSource::fallback_to_local_directory(
                config,
                package,
                package_path,
                "No 'git+' prefix found.",
            );
        }
        let mut url = url::Url::parse(&source_string[GIT_SOURCE_PREFIX.len()..])?;
        let mut query_pairs = url.query_pairs();
        let branch = query_pairs
            .find(|(k, _)| k == "branch")
            .map(|(_, v)| v.to_string());
        let rev = if let Some((_, rev)) = query_pairs.find(|(k, _)| k == "rev") {
            rev.to_string()
        } else if let Some(rev) = url.fragment() {
            rev.to_string()
        } else {
            return ResolvedSource::fallback_to_local_directory(
                config,
                package,
                package_path,
                "No git revision found.",
            );
        };
        url.set_query(None);
        url.set_fragment(None);
        Ok(ResolvedSource::Git(GitSource {
            url,
            rev,
            r#ref: branch,
            sha256: None,
        }))
    }

    fn fallback_to_local_directory(
        config: &GenerateConfig,
        package: &Package,
        package_path: impl AsRef<Path>,
        warning: &str,
    ) -> Result<ResolvedSource, Error> {
        let path = Self::relative_directory(config, package_path)?;
        eprintln!(
            "WARNING: {} Falling back to local directory for crate {} with source {}: {}",
            warning,
            package.id,
            package
                .source
                .as_ref()
                .map(std::string::ToString::to_string)
                .unwrap_or_else(|| "N/A".to_string()),
            &path.to_string_lossy()
        );
        Ok(ResolvedSource::LocalDirectory(LocalDirectorySource::new(
            path,
        )))
    }

    pub(crate) fn relative_directory(
        config: &GenerateConfig,
        package_path: impl AsRef<Path>,
    ) -> Result<PathBuf, Error> {
        // Use local directory. This is the local cargo crate directory in the worst case.

        let output_build_file_directory = Self::output_directory(config)?;

        Ok(if package_path.as_ref() == output_build_file_directory {
            "./.".into()
        } else {
            let path = diff_paths(package_path.as_ref(), &output_build_file_directory)
                .unwrap_or_else(|| package_path.as_ref().to_path_buf());
            if &path == "../" {
                path.join(PathBuf::from("."))
            } else if path.starts_with("../") {
                path
            } else {
                PathBuf::from("./").join(path)
            }
        })
    }

    /// The canonicalized directory of the generated file, which the paths of
    /// local crates are relative to.
    pub(crate) fn output_directory(config: &GenerateConfig) -> Result<PathBuf, Error> {
        let mut output_build_file_directory = config
            .output
            .parent()
            .ok_or_else(|| {
                format_err!(
                    "could not get parent of output file '{}'.",
                    config.output.to_string_lossy()
                )
            })?
            .to_path_buf();

        if output_build_file_directory.is_relative() {
            // Deal with "empty" path. E.g. the parent of "Cargo.nix" is "".
            output_build_file_directory = Path::new(".").join(output_build_file_directory);
        }

        output_build_file_directory.canonicalize().map_err(|e| {
            format_err!(
                "could not canonicalize output file directory '{}': {}",
                output_build_file_directory.to_string_lossy(),
                e
            )
        })
    }

    pub fn sha256(&self) -> Option<&String> {
        match self {
            Self::CratesIo(CratesIoSource { sha256, .. })
            | Self::Registry(RegistrySource { sha256, .. })
            | Self::Git(GitSource { sha256, .. }) => sha256.as_ref(),
            _ => None,
        }
    }

    pub fn with_sha256(&self, sha256: String) -> Self {
        match self {
            Self::CratesIo(source) => Self::CratesIo(CratesIoSource {
                sha256: Some(sha256),
                ..source.clone()
            }),
            Self::Registry(source) => Self::Registry(RegistrySource {
                sha256: Some(sha256),
                ..source.clone()
            }),
            Self::Git(source) => Self::Git(GitSource {
                sha256: Some(sha256),
                ..source.clone()
            }),
            _ => self.clone(),
        }
    }

    pub fn without_sha256(&self) -> Self {
        match self {
            Self::CratesIo(source) => Self::CratesIo(CratesIoSource {
                sha256: None,
                ..source.clone()
            }),
            Self::Registry(source) => Self::Registry(RegistrySource {
                sha256: None,
                ..source.clone()
            }),
            Self::Git(source) => Self::Git(GitSource {
                sha256: None,
                ..source.clone()
            }),
            _ => self.clone(),
        }
    }
}

impl Display for ResolvedSource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::CratesIo(source) => source.fmt(f),
            Self::Registry(source) => source.fmt(f),
            Self::Git(source) => source.fmt(f),
            Self::LocalDirectory(source) => source.fmt(f),
            Self::Nix(source) => source.fmt(f),
        }
    }
}

impl CratesIoSource {
    pub fn url(&self) -> String {
        // https://www.pietroalbini.org/blog/downloading-crates-io/
        // Not rate-limited, CDN URL.
        format!(
            "https://static.crates.io/crates/{name}/{name}-{version}.crate",
            name = self.name,
            version = self.version
        )
    }
}

impl RegistrySource {
    pub fn url(&self) -> String {
        unimplemented!()
    }
}

impl Display for CratesIoSource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.url())
    }
}

impl Display for RegistrySource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.url())
    }
}

impl Display for GitSource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let base = format!("{}#{}", self.url, self.rev);
        if let Some(branch) = self.r#ref.as_ref() {
            write!(f, "{} branch: {}", base, branch)
        } else {
            write!(f, "{}", base)
        }
    }
}

impl Display for LocalDirectorySource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.path.to_str().unwrap())
    }
}

impl Display for NixSource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        if let Some(attr) = self.attr.as_ref() {
            write!(f, "({}).{}", self.file, attr)
        } else {
            write!(f, "{}", self.file)
        }
    }
}

/// Normalize a package name such as cargo does.
fn normalize_package_name(package_name: &str) -> String {
    package_name.replace('-', "_")
}

#[derive(Debug)]
/// Helper to retrieve the `ResolvedDependency` structs for a package/crate.
///
/// For this, we need to join the information from `Dependency`, which contains
/// the dependency requirements as specified in `Cargo.toml`, and `NodeDep` which
/// contains the resolved package to use. Unfortunately, there is no simply key
/// on which to perform the join in the general case.
struct ResolvedDependencies<'a> {
    package: &'a Package,
    /// Packages references in the NodeDeps of this package.
    resolved_packages_by_crate_name: HashMap<String, Vec<&'a Package>>,
}

impl<'a> ResolvedDependencies<'a> {
    fn new(
        metadata: &'a IndexedMetadata,
        package: &'a Package,
    ) -> Result<ResolvedDependencies<'a>, Error> {
        let node: &Node = metadata.nodes_by_id.get(&package.id).ok_or_else(|| {
            format_err!(
                "Could not find node for {}.\n-- Package\n{}",
                &package.id,
                to_string_pretty(&package).unwrap_or_else(|_| "ERROR".to_string())
            )
        })?;

        let mut resolved_packages_by_crate_name: HashMap<String, Vec<&'a Package>> = HashMap::new();
        for node_dep in &node.deps {
            let package = metadata.pkgs_by_id.get(&node_dep.pkg).ok_or_else(|| {
                format_err!(
                    "No matching package for dependency with package id {} in {}.\n-- Package\n{}\n-- Node\n{}",
                    node_dep.pkg,
                    package.id,
                    to_string_pretty(&package).unwrap_or_else(|_| "ERROR".to_string()),
                    to_string_pretty(&node).unwrap_or_else(|_| "ERROR".to_string()),
                )
            })?;
            let packages = resolved_packages_by_crate_name
                .entry(normalize_package_name(&package.name))
                .or_default();
            packages.push(package);
        }
        Ok(ResolvedDependencies {
            package,
            resolved_packages_by_crate_name,
        })
    }

    fn filtered_dependencies(
        &self,
        filter: impl Fn(&Dependency) -> bool,
    ) -> Vec<ResolvedDependency> {
        let ResolvedDependencies {
            package,
            resolved_packages_by_crate_name,
        } = self;

        let mut resolved = package
            .dependencies
            .iter()
            .filter(|package_dep| filter(package_dep))
            .flat_map(|package_dep| {
                let name: String = normalize_package_name(&package_dep.name);
                let resolved = resolved_packages_by_crate_name
                    .get(&name)
                    .and_then(|packages| {
                        let matches = packages
                            .iter()
                            .filter(|p| package_dep.req.matches(&p.version))
                            .collect::<Vec<_>>();

                        // Strip prerelease/build info from versions if we
                        // did not find an exact match.
                        //
                        // E.g. "*" does not match a prerelease version in this
                        // library but cargo thinks differently.
                        let matches = if matches.is_empty() {
                            packages
                                .iter()
                                .filter(|p| {
                                    let without_metadata = {
                                        let mut version = p.version.clone();
                                        version.pre = semver::Prerelease::EMPTY;
                                        version.build = semver::BuildMetadata::EMPTY;
                                        version
                                    };
                                    package_dep.req.matches(&without_metadata)
                                })
                                .collect()
                        } else {
                            matches
                        };

                        // It is possible to have multiple packages that match the name and version
                        // requirement of the dependency. In particular if there are multiple
                        // dependencies on the same package via git at different revisions - in
                        // that case `package_dep.req` is set to `*` so we can't use the version
                        // requirement to match the appropriate locked package with the dependency.
                        // Instead it's necessary to compare by source instead.
                        let matches = if matches.len() > 1 {
                            matches
                                .into_iter()
                                .filter(|p| {
                                    sources_match(
                                        package_dep.source.as_ref().map(|s| s.repr.as_str()),
                                        p.source.as_ref(),
                                    )
                                        .unwrap_or(false)
                                })
                                .collect()
                        } else {
                            matches
                        };

                        if matches.len() == 1 {
                            Some(matches[0])
                        } else if matches.is_empty() {
                            None
                        } else {
                            panic!("Could not find an unambiguous package match for dependency, {}. Candidates are: {}", &package_dep.name, matches.iter().map(|p| &p.id).join(", "));
                        }
                    });

                let dep_package = resolved?;

                Some(ResolvedDependency {
                    name: package_dep.name.clone(),
                    rename: package_dep.rename.clone(),
                    package_id: dep_package.id.clone(),
                    target: package_dep.target.clone(),
                    optional: package_dep.optional,
                    uses_default_features: package_dep.uses_default_features,
                    features: package_dep.features.clone(),
                })
            })
            .collect::<Vec<ResolvedDependency>>();

        resolved.sort_by(|d1, d2| d1.package_id.cmp(&d2.package_id));
        resolved
    }
}

fn sources_match(
    dependency_source: Option<&str>,
    package_source: Option<&Source>,
) -> Result<bool, anyhow::Error> {
    let Some(dependency_source) = dependency_source else {
        return Ok(package_source.is_none());
    };
    let Some(package_source) = package_source else {
        return Ok(false); // fail if dependency has a source, but package does not
    };

    let dependency = Url::parse(dependency_source)?;
    let package = Url::parse(&package_source.repr)?;

    let scheme_matches = dependency.scheme() == package.scheme();
    let domain_matches = dependency.domain() == package.domain();
    let path_matches = dependency.path() == package.path();
    let query_matches = {
        let package_query = package.query_pairs().collect::<HashMap<_, _>>();
        dependency.query_pairs().all(|(key, dep_value)| {
            package_query
                .get(&key)
                .is_some_and(|pkg_value| &dep_value == pkg_value)
        })
    };

    Ok(scheme_matches && domain_matches && path_matches && query_matches)
}

/// Converts one type into another by serializing/deserializing it.
///
/// Therefore, the output json of `I` must be deserializable to `O`.
#[allow(unused)]
#[cfg(test)]
fn serialize_deserialize<I: Serialize, O>(input: &I) -> O
where
    for<'d> O: Deserialize<'d>,
{
    let json_string = serde_json::to_string(input).expect("serialize");
    let deserialized: Result<O, _> = serde_json::from_str(&json_string);
    deserialized.expect("deserialize")
}

#[test]
pub fn resolved_dependencies_new_with_double_crate() {
    let mut env = test::MetadataEnv::default();

    let mut main = env.add_package_and_node("main");
    main.make_root();
    main.add_dependency("futures")
        .version_and_package_id("0.1.0")
        .update_package_dep(|d| d.rename = Some("futures01".to_string()))
        .update_node_dep(|n| n.name = "futures01".to_string());
    main.add_dependency("futures")
        .version_and_package_id("0.3.0")
        .update_package_dep(|d| {
            d.uses_default_features = false;
            d.features = vec!["compat".to_string()];
        });

    let indexed = env.indexed_metadata();

    let root_package = &indexed.root_package().expect("root package");
    let resolved_deps = ResolvedDependencies::new(&indexed, root_package).unwrap();

    assert_eq!(
        resolved_deps.resolved_packages_by_crate_name.len(),
        1,
        "unexpected packages_by_crate_name: {}",
        serde_json::to_string_pretty(&resolved_deps.resolved_packages_by_crate_name).unwrap()
    );
    assert!(
        resolved_deps
            .resolved_packages_by_crate_name
            .contains_key("futures"),
        "unexpected packages_by_crate_name: {}",
        serde_json::to_string_pretty(&resolved_deps.resolved_packages_by_crate_name).unwrap()
    );
    assert_eq!(
        resolved_deps
            .resolved_packages_by_crate_name
            .get("futures")
            .unwrap()
            .len(),
        2,
        "unexpected packages_by_crate_name: {}",
        serde_json::to_string_pretty(&resolved_deps.resolved_packages_by_crate_name).unwrap()
    );

    env.close();
}

#[test]
pub fn resolved_dependencies_filtered_dependencies_with_double_crate() {
    let mut env = test::MetadataEnv::default();

    let mut main = env.add_package_and_node("main");
    main.make_root();
    main.add_dependency("futures")
        .version_and_package_id("0.1.0")
        .update_package_dep(|d| d.rename = Some("futures01".to_string()))
        .update_node_dep(|n| n.name = "futures01".to_string());
    main.add_dependency("futures")
        .version_and_package_id("0.3.0")
        .update_package_dep(|d| {
            d.uses_default_features = false;
            d.features = vec!["compat".to_string()];
        });

    let indexed = env.indexed_metadata();

    let root_package = &indexed.root_package().expect("root package");
    let resolved_deps = ResolvedDependencies::new(&indexed, root_package).unwrap();

    let filtered_deps = resolved_deps.filtered_dependencies(|d| {
        d.kind == DependencyKind::Normal || d.kind == DependencyKind::Unknown
    });

    assert_eq!(
        filtered_deps.len(),
        2,
        "unexpected resolved dependencies: {}",
        serde_json::to_string_pretty(&filtered_deps).unwrap()
    );

    env.close();
}

#[derive(Debug, Deserialize, Serialize)]
pub struct ResolvedDependency {
    pub name: String,
    /// New name for the dependency if it is renamed.
    pub rename: Option<String>,
    pub package_id: PackageId,
    /// The cfg expression for conditionally enabling the dependency (if any).
    /// Can also be a target "triplet".
    pub target: Option<Platform>,
    /// Whether this dependency is optional and thus needs to be enabled via a feature.
    pub optional: bool,
    /// Whether the crate uses this dependency with default features enabled.
    pub uses_default_features: bool,
    /// Extra-enabled features.
    pub features: Vec<String>,
}

#[test]
pub fn local_crates_src_path() {
    let local_crates_src_path =
        |path: &str| LocalDirectorySource::new(PathBuf::from(path)).local_crates_src_path;
    assert_eq!(local_crates_src_path("./."), Some("".to_string()));
    assert_eq!(local_crates_src_path("./foo"), Some("/foo".to_string()));
    assert_eq!(
        local_crates_src_path("./crates/foo"),
        Some("/crates/foo".to_string())
    );
    assert_eq!(local_crates_src_path("../foo"), Some("/../foo".to_string()));
    assert_eq!(local_crates_src_path("../."), Some("/..".to_string()));
    assert_eq!(local_crates_src_path("/abs/foo"), None);
}

#[test]
pub fn nested_crates_not_through_symlinks() {
    let tmp = tempfile::tempdir().unwrap();
    let ws = tmp.path().canonicalize().unwrap();
    std::fs::create_dir_all(ws.join("crates/a/real")).unwrap();
    std::fs::create_dir_all(ws.join("elsewhere/linked")).unwrap();
    std::os::unix::fs::symlink(ws.join("elsewhere"), ws.join("crates/a/link")).unwrap();
    let paths = ["./crates/a", "./crates/a/real", "./crates/a/link/linked"];
    let mut sources: Vec<LocalDirectorySource> = paths
        .iter()
        .map(|p| LocalDirectorySource::new(PathBuf::from(p)))
        .collect();
    fill_nested_crates(&mut sources.iter_mut().collect::<Vec<_>>(), &ws);
    assert_eq!(sources[0].nested_crates(), ["/real".to_string()]);
}

#[test]
pub fn nested_crates() {
    let paths = [
        "./.",
        "./crates/foo",
        "./crates/foo/nested",
        "./crates/foo/nested/deeper",
        "./crates/foobar",
        "./crates/foo/other",
        "../outside",
        "../.",
        "/abs/foo",
        "/abs/foo/bar",
        "/top/ws/crates/foo/abs",
    ];
    let mut sources: Vec<LocalDirectorySource> = paths
        .iter()
        .map(|p| LocalDirectorySource::new(PathBuf::from(p)))
        .collect();
    fill_nested_crates(
        &mut sources.iter_mut().collect::<Vec<_>>(),
        Path::new("/top/ws"),
    );
    let nested: BTreeMap<&str, Vec<&str>> = paths
        .iter()
        .zip(&sources)
        .map(|(p, s)| (*p, s.nested_crates().iter().map(String::as_str).collect()))
        .collect();
    let expected: BTreeMap<&str, Vec<&str>> = [
        // Not "/crates/foo/nested" etc., which are inside "/crates/foo".
        ("./.", vec!["/crates/foo", "/crates/foobar"]),
        ("./crates/foo", vec!["/abs", "/nested", "/other"]),
        ("./crates/foo/nested", vec!["/deeper"]),
        ("./crates/foo/nested/deeper", vec![]),
        ("./crates/foobar", vec![]),
        ("./crates/foo/other", vec![]),
        ("../outside", vec![]),
        ("../.", vec!["/outside", "/ws"]),
        ("/abs/foo", vec!["/bar"]),
        ("/abs/foo/bar", vec![]),
        ("/top/ws/crates/foo/abs", vec![]),
    ]
    .into_iter()
    .collect();
    assert_eq!(nested, expected);
}

#[test]
pub fn targets_without_harness_from_manifest() {
    let manifest: toml::Table = toml::from_str(
        r#"
        [package]
        name = "p"

        [[bench]]
        name = "plain"
        harness = false

        [[bench]]
        name = "harnessed"
        harness = true

        [[bench]]
        name = "default"
        "#,
    )
    .unwrap();
    assert_eq!(
        targets_without_harness(&manifest, "bench")
            .into_iter()
            .collect::<Vec<_>>(),
        vec!["plain".to_string()]
    );
    let without_benches: toml::Table = toml::from_str("[package]\nname = \"p\"").unwrap();
    assert!(targets_without_harness(&without_benches, "bench").is_empty());
    assert!(targets_without_harness(&manifest, "test").is_empty());
}

/// Cargo.nix records `harness = false` of the integration tests that `cargo
/// test` runs.
#[test]
pub fn harness_of_integration_tests() {
    let manifest: toml::Table = toml::from_str(
        r#"
        [[test]]
        name = "custom-main"
        harness = false

        [[test]]
        name = "harnessed"

        [[bench]]
        name = "harnessed"
        harness = false
        "#,
    )
    .unwrap();
    assert_eq!(
        targets_without_harness(&manifest, "test")
            .into_iter()
            .collect::<Vec<_>>(),
        vec!["custom-main".to_string()]
    );
}

/// The examples and benchmarks of the sample project
/// `examples_and_benches`, with their crate types, required features and
/// harness, as Cargo.nix records them. Not those of its dev-dependency.
#[test]
pub fn examples_and_benches_of_members() {
    use crate::{BuildInfo, GenerateConfig, GenerateInfo};
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../sample_projects/examples_and_benches")
        .canonicalize()
        .unwrap();
    let config = GenerateConfig {
        cargo_toml: vec![dir.join("Cargo.toml")],
        output: dir.join("Cargo.nix"),
        nixpkgs_path: "<nixpkgs>".to_string(),
        crate_hashes_json: dir.join("crate-hashes.json"),
        other_metadata_options: vec![],
        use_cargo_lock_checksums: true,
        read_crate_hashes: true,
        registry_hashes_json: dir.join("registry-hashes.json"),
        crate_metadata: false,
        generate_json: None,
        embed_lib: false,
        crate2nix_lib_default: false,
        crate2nix_lib_path: None,
        locked: true,
    };
    let build_info = BuildInfo::for_config(&GenerateInfo::default(), &config).unwrap();
    let member = build_info
        .crates
        .iter()
        .find(|c| c.crate_name == "examples_and_benches")
        .unwrap();
    let examples: Vec<_> = member
        .examples
        .iter()
        .map(|t| {
            (
                t.name.as_str(),
                t.src_path.to_str().unwrap(),
                t.crate_types.clone(),
                t.required_features.clone(),
            )
        })
        .collect();
    assert_eq!(
        examples,
        vec![
            (
                "needs_extra",
                "examples/needs_extra.rs",
                vec!["bin".to_string()],
                vec!["extra".to_string()]
            ),
            (
                "plugin",
                "examples/plugin/main.rs",
                vec!["cdylib".to_string()],
                vec![]
            ),
            (
                "simple",
                "examples/simple.rs",
                vec!["bin".to_string()],
                vec![]
            ),
        ]
    );
    let benches: Vec<_> = member
        .benches
        .iter()
        .map(|t| (t.name.as_str(), t.src_path.to_str().unwrap(), t.harness))
        .collect();
    assert_eq!(
        benches,
        vec![
            ("harnessed", "benches/harnessed.rs", true),
            ("plain", "benches/plain.rs", false),
        ]
    );
    let dev_helper = build_info
        .crates
        .iter()
        .find(|c| c.crate_name == "dev_helper")
        .unwrap();
    assert!(dev_helper.examples.is_empty() && dev_helper.benches.is_empty());
}

#[test]
pub fn integration_test_names_as_build_rust_crate() {
    let dir = tempfile::tempdir().expect("tempdir");
    let tests = dir.path().join("tests");
    assert!(integration_test_names(&tests).is_empty());
    for file in [
        "a.rs",
        "main.rs",
        "b/main.rs",
        "c/other.rs",
        "deep/er/main.rs",
        "notes.txt",
    ] {
        let path = tests.join(file);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, "").unwrap();
    }
    assert_eq!(integration_test_names(&tests), vec!["a", "b", "main"]);
}

#[test]
pub fn build_target_records_doc_and_doctest() {
    let package = test::lib_package("doc_targets", "1.0.0");
    let dir = package
        .manifest_path
        .parent()
        .unwrap()
        .as_std_path()
        .canonicalize()
        .unwrap();
    std::fs::create_dir_all(dir.join("src")).unwrap();
    std::fs::write(dir.join("src/lib.rs"), "").unwrap();
    std::fs::write(dir.join("src/main.rs"), "fn main() {}").unwrap();

    let lib = BuildTarget::new(&test::lib_target(&package, "lib"), &dir).unwrap();
    assert!(lib.doc);
    assert!(lib.doctest);

    let mut bin_target = test::bin_target(&package, "main");
    bin_target.doc = false;
    let bin = BuildTarget::new(&bin_target, &dir).unwrap();
    assert!(!bin.doc);
    assert!(!bin.doctest);
    assert_eq!(bin.src_path, PathBuf::from("src/main.rs"));

    package.close().unwrap();
}
