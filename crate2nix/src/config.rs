//! Managing `crate2nix-generate.json`, the settings of `crate2nix generate`
//! (formerly `crate2nix.json`).

use anyhow::{bail, format_err, Context, Error};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fmt::Display,
    fs::File,
    io::{BufReader, BufWriter},
    path::{Component, Path, PathBuf},
    sync::atomic::{AtomicBool, Ordering},
};

/// The file name of the settings of `crate2nix generate`.
pub const GENERATE_JSON: &str = "crate2nix-generate.json";

/// The former name of [`GENERATE_JSON`], still read, with a deprecation warning.
pub const DEPRECATED_GENERATE_JSON: &str = "crate2nix.json";

/// Returns the path of the settings of `crate2nix generate` in `dir`:
/// `crate2nix-generate.json`, or the deprecated `crate2nix.json` if only that
/// exists (with a warning, printed once per process). If neither exists, it
/// returns the path of `crate2nix-generate.json`, which e.g.
/// `crate2nix source add` then creates. Both existing is an error, since it
/// would be unclear which one applies.
pub fn generate_json_in(dir: &Path) -> Result<PathBuf, Error> {
    let new = dir.join(GENERATE_JSON);
    let old = dir.join(DEPRECATED_GENERATE_JSON);
    match (new.exists(), old.exists()) {
        (true, true) => bail!(
            "Found both {} and {}. {} is the former name of {}: \
             merge them into {} and remove {}.",
            new.to_string_lossy(),
            old.to_string_lossy(),
            DEPRECATED_GENERATE_JSON,
            GENERATE_JSON,
            GENERATE_JSON,
            DEPRECATED_GENERATE_JSON,
        ),
        (false, true) => {
            static WARNED: AtomicBool = AtomicBool::new(false);
            if !WARNED.swap(true, Ordering::Relaxed) {
                eprintln!(
                    "warning: {} is deprecated: rename it to {} once everyone who generates \
                     Cargo.nix for the project uses crate2nix 0.16 or later (the old name \
                     will stop working in a later release).",
                    old.to_string_lossy(),
                    GENERATE_JSON,
                );
            }
            Ok(old)
        }
        _ => Ok(new),
    }
}

impl Config {
    /// Read config from path.
    pub fn read_from_or_default(path: &Path) -> Result<Config, Error> {
        if !path.exists() {
            return Ok(Config::default());
        }

        let file = File::open(path).context(format!("while opening {}", path.to_string_lossy()))?;
        let reader = BufReader::new(file);
        let config: Config = serde_json::from_reader(reader).context(format!(
            "while deserializing config: {}",
            path.to_string_lossy()
        ))?;
        for (name, source) in &config.sources {
            source.check_subdirectory().context(format!(
                "in source '{}' of {}",
                name,
                path.to_string_lossy()
            ))?;
        }
        Ok(config)
    }

    /// Write config to path.
    pub fn write_to(&self, path: &Path) -> Result<(), Error> {
        let file =
            File::create(path).context(format!("while opening {}", path.to_string_lossy()))?;
        let writer = BufWriter::new(file);
        Ok(serde_json::to_writer_pretty(writer, self)?)
    }
}

/// The settings of `crate2nix generate`, in `crate2nix-generate.json`
/// (formerly `crate2nix.json`).
#[derive(Debug, Default, Serialize, Deserialize)]
pub struct Config {
    /// Out of tree sources.
    #[serde(default)]
    pub sources: BTreeMap<String, Source>,
    /// Whether `crate2nix generate` forwards package metadata that is not needed for
    /// building (`description`, `license`, `repository`, `homepage`) into `Cargo.nix`, as if
    /// `--crate-metadata` was given.
    #[serde(
        default,
        rename = "crateMetadata",
        skip_serializing_if = "std::ops::Not::not"
    )]
    pub crate_metadata: bool,
    /// `false` as if `--no-embed-lib` was given: `Cargo.nix` doesn't embed
    /// crate2nix's Nix library but takes it as its `crate2nixLib` argument.
    #[serde(default, rename = "embedLib", skip_serializing_if = "Option::is_none")]
    pub embed_lib: Option<bool>,
    /// `false` as if `--no-crate2nix-lib-default` was given: a `Cargo.nix`
    /// that doesn't embed crate2nix's library gets no store path as the
    /// default of `crate2nixLib`, e.g. for files kept in a repository.
    #[serde(
        default,
        rename = "crate2nixLibDefault",
        skip_serializing_if = "Option::is_none"
    )]
    pub crate2nix_lib_default: Option<bool>,
    /// "baseConfig" of unreleased versions, which `crate2nix generate`
    /// rejects (see [`Config::check_no_base_config`]); kept as it is when the
    /// file is written.
    #[serde(
        default,
        rename = "baseConfig",
        skip_serializing_if = "Option::is_none"
    )]
    pub base_config: Option<serde_json::Value>,
}

impl Config {
    /// Rejects "baseConfig": unreleased versions of crate2nix generated a
    /// `Cargo.nix` for it, now a `crate2nixConfig` module chooses it. Ignoring
    /// it would change the builds of a project silently.
    pub fn check_no_base_config(&self) -> Result<(), Error> {
        if let Some(base_config) = &self.base_config {
            bail!(
                "\"baseConfig\" in {} is not supported any more: choose the base config in \
                 crate2nix-config.nix instead, e.g. {{ baseConfig = {}; }}, and set \
                 \"embedLib\": false in {} to keep crate2nix's library out of Cargo.nix, \
                 as \"baseConfig\" did. See \
                 https://nix-community.github.io/crate2nix/30_building/36_crate2nix_config/#shipped-with-crate2nix-or-embedded",
                GENERATE_JSON,
                base_config,
                GENERATE_JSON
            );
        }
        Ok(())
    }

    /// Add or replace a source. Returns the old source if there was one.
    pub fn upsert_source(
        &mut self,
        explicit_name: Option<String>,
        source: Source,
    ) -> Option<Source> {
        let name = explicit_name
            .or_else(|| source.name().map(|s| s.to_string()))
            .expect("No name given");
        self.sources.insert(name, source)
    }

    /// Prints all sources to stdout.
    pub fn print_sources(&self) {
        if self.sources.is_empty() {
            eprintln!("No sources configured.\n");
            return;
        }

        let max_len = self
            .sources
            .keys()
            .map(|n| n.len())
            .max()
            .unwrap_or_default();
        for (name, source) in &self.sources {
            println!("{:width$} {}", name, source, width = max_len);
            println!();
            println!(
                "{:width$} crate2nix source add {}",
                "",
                source.as_command(name),
                width = max_len
            );
            println!();
        }
    }
}

/// An out of tree source.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum Source {
    /// Get the source from crates.io.
    CratesIo {
        /// The crate name.
        name: String,
        /// The exact crate version to fetch.
        version: semver::Version,
        /// The sha256 hash of the source.
        sha256: String,
    },
    /// Get the source from crates.io.
    Registry {
        /// The registry's URL
        registry: String,
        /// The crate name.
        name: String,
        /// The exact crate version to fetch.
        version: semver::Version,
        /// The sha256 hash of the source.
        sha256: String,
    },
    /// Get the source from git.
    Git {
        /// The URL of the git repository.
        ///
        /// E.g. https://github.com/kolloch/crate2nix.git
        url: url::Url,
        /// The revision hash.
        rev: String,
        /// The sha256 of the fetched result.
        sha256: String,
        /// The directory of the crate (or workspace) to build in the fetched
        /// source, relative to its root, e.g. `rust/my-crate`: crate2nix reads
        /// its `Cargo.toml` instead of the one at the root of the source.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        subdirectory: Option<String>,
    },
    /// Get the source from a nix expression.
    Nix {
        /// The nixfile to include.
        #[serde(flatten)]
        file: NixFile,
        /// A Nix attribute path which will be resolved against the file.
        #[serde(skip_serializing_if = "Option::is_none")]
        attr: Option<String>,
        /// The directory of the crate (or workspace) to build in the fetched
        /// source, relative to its root, e.g. `rust/my-crate`: crate2nix reads
        /// its `Cargo.toml` instead of the one at the root of the source.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        subdirectory: Option<String>,
    },
}

/// A nix file path which is either included by `import` or `callPackage`.
#[derive(Debug, Serialize, Deserialize, PartialEq, Clone, Eq, Hash)]
pub enum NixFile {
    /// A file path that should be imported.
    #[serde(rename = "import")]
    Import(String),
    /// A file path the should be included by `pkgs.callPackage`.
    #[serde(rename = "package")]
    Package(String),
}

impl Display for NixFile {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Import(path) => write!(f, "import {}", path),
            Self::Package(path) => write!(f, "pkgs.callPackage {} {{}}", path),
        }
    }
}

impl NixFile {
    /// Returns the chosen file option as CLI string.
    pub fn as_command(&self) -> String {
        match self {
            Self::Import(path) => format!("--import '{}'", path),
            Self::Package(path) => format!("--package '{}'", path),
        }
    }
}

impl Source {
    /// The name of the source.
    pub fn name(&self) -> Option<&str> {
        match self {
            Source::CratesIo { name, .. } => Some(name),
            Source::Git { url, .. } => {
                let path = url.path();
                let after_last_slash = path.split('/').next_back().unwrap_or(path);
                let without_dot_git = after_last_slash
                    .strip_suffix(".git")
                    .unwrap_or(after_last_slash);
                Some(without_dot_git)
            }
            Source::Nix {
                attr: Some(attr), ..
            } => attr.split('.').next_back().or(if attr.trim().is_empty() {
                None
            } else {
                Some(attr.trim())
            }),
            _ => None,
        }
    }
}

impl Display for Source {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Source::CratesIo {
                name,
                version,
                sha256,
            } => write!(f, "{} {} from crates.io: {}", name, version, sha256),
            Source::Registry {
                name,
                version,
                sha256,
                registry,
                ..
            } => write!(f, "{} {} from {}: {}", name, version, registry, sha256),
            Source::Git {
                url, rev, sha256, ..
            } => write!(f, "{}#{} via git: {}", url, rev, sha256),
            Source::Nix {
                file, attr: None, ..
            } => write!(f, "{}", file),
            Source::Nix {
                file,
                attr: Some(attr),
                ..
            } => write!(f, "({}).{}", file, attr),
        }?;
        match self.subdirectory() {
            Some(subdirectory) => write!(f, " in {}", subdirectory),
            None => Ok(()),
        }
    }
}

impl Source {
    /// Returns a CLI string to reproduce this source.
    pub fn as_command(&self, name: &str) -> String {
        let command = match self {
            Source::CratesIo {
                name: crate_name,
                version,
                ..
            } => format!("cratesIo --name '{}' '{}' '{}'", name, crate_name, version),
            Source::Registry {
                name: crate_name,
                version,
                registry,
                ..
            } => format!(
                "registry --registry '{}' --name '{}' '{}' '{}'",
                registry, name, crate_name, version
            ),
            Source::Git { url, rev, .. } => {
                format!("git --name '{}' '{}' --rev {}", name, url, rev)
            }
            Source::Nix {
                file, attr: None, ..
            } => {
                format!("nix --name '{}' {}", name, file.as_command())
            }
            Source::Nix {
                file,
                attr: Some(attr),
                ..
            } => format!("nix --name '{}' {} '{}'", name, file.as_command(), attr),
        };
        match self.subdirectory() {
            Some(subdirectory) => format!("{} --subdirectory '{}'", command, subdirectory),
            None => command,
        }
    }

    /// The `subdirectory` of a `Git` or `Nix` source, without a trailing
    /// slash: `None` if it is not set or names the root of the source (`""`,
    /// `"."`).
    pub fn subdirectory(&self) -> Option<&str> {
        match self {
            Source::Git { subdirectory, .. } | Source::Nix { subdirectory, .. } => subdirectory
                .as_deref()
                .map(|dir| dir.trim_end_matches('/'))
                .filter(|dir| !dir.is_empty() && *dir != "."),
            _ => None,
        }
    }

    /// Checks that the `subdirectory` is a relative path within the source.
    pub fn check_subdirectory(&self) -> Result<(), Error> {
        if let Some(subdirectory) = self.subdirectory() {
            check_subdirectory(subdirectory)?;
        }
        Ok(())
    }
}

/// Checks that `subdirectory` is a relative path within a source: no absolute
/// path, no `..`.
pub fn check_subdirectory(subdirectory: &str) -> Result<(), Error> {
    let within = std::path::Path::new(subdirectory)
        .components()
        .all(|c| matches!(c, Component::Normal(_) | Component::CurDir));
    if within {
        Ok(())
    } else {
        Err(format_err!(
            "the subdirectory of a source must be a relative path within the source, \
             without '..': {:?}",
            subdirectory
        ))
    }
}

#[test]
fn crate_metadata_config() {
    let config: Config = serde_json::from_str(r#"{ "crateMetadata": true }"#).unwrap();
    assert!(config.crate_metadata);
    assert!(config.sources.is_empty());
    assert_eq!(config.embed_lib, None);
    assert!(config.check_no_base_config().is_ok());

    let config: Config = serde_json::from_str(r#"{ "baseConfig": "0.16" }"#).unwrap();
    let error = config.check_no_base_config().unwrap_err().to_string();
    assert!(error.contains(r#"{ baseConfig = "0.16"; }"#), "{}", error);
    assert_eq!(
        serde_json::to_string(&config).unwrap(),
        r#"{"sources":{},"baseConfig":"0.16"}"#
    );

    let config: Config = serde_json::from_str(r#"{ "embedLib": false }"#).unwrap();
    assert_eq!(config.embed_lib, Some(false));
    assert_eq!(config.crate2nix_lib_default, None);

    let config: Config = serde_json::from_str(r#"{ "crate2nixLibDefault": false }"#).unwrap();
    assert_eq!(config.crate2nix_lib_default, Some(false));

    let config: Config = serde_json::from_str(r#"{ "sources": {} }"#).unwrap();
    assert!(!config.crate_metadata);
    // Not written back when off, so `crate2nix source add` keeps existing files unchanged.
    assert_eq!(serde_json::to_string(&config).unwrap(), r#"{"sources":{}}"#);
}

#[test]
fn generate_json_in_prefers_new_name_and_falls_back() {
    let dir = tempfile::tempdir().unwrap();
    let new = dir.path().join(GENERATE_JSON);
    let old = dir.path().join(DEPRECATED_GENERATE_JSON);

    // Neither: the new name, to be created.
    assert_eq!(generate_json_in(dir.path()).unwrap(), new);

    // Only the old one: still read.
    std::fs::write(&old, "{}").unwrap();
    assert_eq!(generate_json_in(dir.path()).unwrap(), old);

    // Both: an error that names both.
    std::fs::write(&new, "{}").unwrap();
    let err = generate_json_in(dir.path()).unwrap_err().to_string();
    assert!(
        err.contains(GENERATE_JSON) && err.contains(DEPRECATED_GENERATE_JSON),
        "{}",
        err
    );

    // Only the new one.
    std::fs::remove_file(&old).unwrap();
    assert_eq!(generate_json_in(dir.path()).unwrap(), new);
}

#[test]
fn source_subdirectory() {
    let git = |subdirectory: Option<&str>| -> Source {
        let mut json = serde_json::json!({
            "type": "Git",
            "url": "https://github.com/kolloch/crate2nix.git",
            "rev": "abc",
            "sha256": "123",
        });
        if let Some(subdirectory) = subdirectory {
            json["subdirectory"] = subdirectory.into();
        }
        serde_json::from_value(json).unwrap()
    };

    // Without it, the source serializes as before.
    let without = git(None);
    assert_eq!(without.subdirectory(), None);
    assert!(!serde_json::to_string(&without)
        .unwrap()
        .contains("subdirectory"));
    assert_eq!(
        without.as_command("n"),
        "git --name 'n' 'https://github.com/kolloch/crate2nix.git' --rev abc"
    );

    assert_eq!(git(Some("rust/crate/")).subdirectory(), Some("rust/crate"));
    assert_eq!(
        git(Some("rust")).as_command("n"),
        "git --name 'n' 'https://github.com/kolloch/crate2nix.git' --rev abc --subdirectory 'rust'"
    );
    assert_eq!(git(Some(".")).subdirectory(), None);
    assert_eq!(git(Some("")).subdirectory(), None);

    assert!(git(Some("rust")).check_subdirectory().is_ok());
    assert!(git(Some("./rust")).check_subdirectory().is_ok());
    assert!(git(Some("../rust")).check_subdirectory().is_err());
    assert!(git(Some("rust/../..")).check_subdirectory().is_err());
    assert!(git(Some("/rust")).check_subdirectory().is_err());

    let nix: Source = serde_json::from_str(
        r#"{ "type": "Nix", "import": "./sources.nix", "attr": "a", "subdirectory": "rust" }"#,
    )
    .unwrap();
    assert_eq!(nix.subdirectory(), Some("rust"));
    assert_eq!(nix.to_string(), "(import ./sources.nix).a in rust");
}

#[test]
fn config_with_subdirectory_outside_of_the_source_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join(GENERATE_JSON);
    std::fs::write(
        &path,
        r#"{ "sources": { "s": { "type": "Nix", "import": "./s.nix", "subdirectory": "../x" } } }"#,
    )
    .unwrap();
    let error = Config::read_from_or_default(&path).unwrap_err();
    assert!(
        format!("{:#}", error).contains("in source 's'"),
        "{:#}",
        error
    );
}
