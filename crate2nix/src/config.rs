//! Managing the `crate2nix.json` config.

use anyhow::{bail, Context, Error};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fmt::Display,
    fs::File,
    io::{BufReader, BufWriter},
    path::Path,
};

impl Config {
    /// Read config from path.
    pub fn read_from_or_default(path: &Path) -> Result<Config, Error> {
        if !path.exists() {
            return Ok(Config::default());
        }

        let file = File::open(path).context(format!("while opening {}", path.to_string_lossy()))?;
        let reader = BufReader::new(file);
        serde_json::from_reader(reader).context(format!(
            "while deserializing config: {}",
            path.to_string_lossy()
        ))
    }

    /// Write config to path.
    pub fn write_to(&self, path: &Path) -> Result<(), Error> {
        let file =
            File::create(path).context(format!("while opening {}", path.to_string_lossy()))?;
        let writer = BufWriter::new(file);
        Ok(serde_json::to_writer_pretty(writer, self)?)
    }
}

/// Checks the name of a `crate2nixConfig` base config, e.g. "0.16", given to
/// `crate2nix generate --base-config` or as "baseConfig" in `crate2nix.json`.
/// Whether it exists is checked when `Cargo.nix` is evaluated, by the library
/// it gets, which may be newer than this crate2nix.
pub fn check_base_config_name(name: &str) -> Result<(), Error> {
    if name.is_empty()
        || !name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
    {
        bail!(
            "Invalid base config {:?}: use the name of a crate2nixConfig base config, e.g. \"0.16\".",
            name
        );
    }
    Ok(())
}

/// The `crate2nix.json` config data.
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
    /// The `crate2nixConfig` base config to generate `Cargo.nix` for, as if
    /// `--base-config` was given.
    #[serde(
        default,
        rename = "baseConfig",
        skip_serializing_if = "Option::is_none"
    )]
    pub base_config: Option<String>,
    /// `false` as if `--no-crate2nix-lib-default` was given: a `Cargo.nix`
    /// generated with a base config gets no store path as the default of
    /// `crate2nixLib`, e.g. for files kept in a repository.
    #[serde(
        default,
        rename = "crate2nixLibDefault",
        skip_serializing_if = "Option::is_none"
    )]
    pub crate2nix_lib_default: Option<bool>,
}

impl Config {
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
    },
    /// Get the source from a nix expression.
    Nix {
        /// The nixfile to include.
        #[serde(flatten)]
        file: NixFile,
        /// A Nix attribute path which will be resolved against the file.
        #[serde(skip_serializing_if = "Option::is_none")]
        attr: Option<String>,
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
            Source::Git { url, rev, sha256 } => write!(f, "{}#{} via git: {}", url, rev, sha256),
            Source::Nix { file, attr: None } => write!(f, "{}", file),
            Source::Nix {
                file,
                attr: Some(attr),
            } => write!(f, "({}).{}", file, attr),
        }
    }
}

impl Source {
    /// Returns a CLI string to reproduce this source.
    pub fn as_command(&self, name: &str) -> String {
        match self {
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
            Source::Nix { file, attr: None } => {
                format!("nix --name '{}' {}", name, file.as_command())
            }
            Source::Nix {
                file,
                attr: Some(attr),
            } => format!("nix --name '{}' {} '{}'", name, file.as_command(), attr),
        }
    }
}

#[test]
fn crate_metadata_config() {
    let config: Config = serde_json::from_str(r#"{ "crateMetadata": true }"#).unwrap();
    assert!(config.crate_metadata);
    assert!(config.sources.is_empty());
    assert_eq!(config.base_config, None);

    let config: Config = serde_json::from_str(r#"{ "baseConfig": "0.16" }"#).unwrap();
    assert_eq!(config.base_config.as_deref(), Some("0.16"));
    assert_eq!(config.crate2nix_lib_default, None);

    let config: Config = serde_json::from_str(r#"{ "crate2nixLibDefault": false }"#).unwrap();
    assert_eq!(config.crate2nix_lib_default, Some(false));

    assert!(check_base_config_name("0.16").is_ok());
    assert!(check_base_config_name("0.16-workspace").is_ok());
    assert!(check_base_config_name("").is_err());
    assert!(check_base_config_name("0.16\n, x ? 1").is_err());

    let config: Config = serde_json::from_str(r#"{ "sources": {} }"#).unwrap();
    assert!(!config.crate_metadata);
    // Not written back when off, so `crate2nix source add` keeps existing files unchanged.
    assert_eq!(serde_json::to_string(&config).unwrap(), r#"{"sources":{}}"#);
}
