use clap::{ArgAction, ArgGroup, CommandFactory, Parser, Subcommand, ValueEnum};
use clap_complete::Shell;
use std::path::{Path, PathBuf};

use anyhow::{bail, Error};
use crate2nix::{
    config::{Config, NixFile},
    render,
};
use semver::Version;
use serde::Deserialize;
use serde::Serialize;

const DEFAULT_OUTPUT: &str = "./Cargo.nix";
const DEFAULT_JSON_OUTPUT: &str = "./Cargo.json";

#[derive(Debug, Parser, Deserialize, Serialize)]
#[command(
    name = "crate2nix",
    about = "Nix build file generator for a cargo rust projects.",
    version,
    propagate_version = true
)]
pub enum Opt {
    #[command(
        name = "generate",
        about = "Generates a Cargo.nix file from a cargo rust project.",
        // `-h` is taken by `--crate-hashes`, so help is only available as `--help`.
        disable_help_flag = true
    )]
    Generate {
        #[arg(
            short = 'c',
            long = "config",
            value_name = "FILE",
            help = "The path to the settings of `crate2nix generate`. \
                    Default: ./crate2nix-generate.json, or the deprecated ./crate2nix.json \
                    if only that exists."
        )]
        crate2nix_json: Option<PathBuf>,

        #[arg(
            short = 'f',
            long = "cargo-toml",
            num_args = 1..,
            help = "The path to the Cargo.toml of the project."
        )]
        cargo_toml: Vec<PathBuf>,

        #[arg(
            long = "all-features",
            help = "Resolve project dependencies with all features enabled. \
                    This is the default and does not need to be specified. \
                    Users can choose their sub set of features and evaluation time so \
                    that one generated build file can be used for different feature selections."
        )]
        all_features: bool,

        #[arg(
            long = "default-features",
            help = "Enables the default default features \
                    (instead of all features as is the default). \
                    Often combined with --features to add selected features on top."
        )]
        default_features: bool,

        #[arg(
            long = "no-default-features",
            help = "Disables all features. \
                    Often combined with --features to reenable selected features."
        )]
        no_default_features: bool,

        #[arg(
            long = "features",
            num_args = 1..,
            help = "Resolve project dependencies additionally with these features enabled. \
                    By default, all features are resolved."
        )]
        features: Vec<String>,

        #[arg(
            short = 'o',
            long = "output",
            help = "The path of the output.nix file. Uses ./Cargo.nix by default."
        )]
        output: Option<PathBuf>,

        #[arg(
            short = 'n',
            long = "nixpkgs-path",
            help = "The default path for the nixpkgs to use.",
            default_value = "<nixpkgs>"
        )]
        nixpkgs_path: String,

        #[arg(
            short = 'h',
            long = "crate-hashes",
            help = "The path to the crate hash cache file. \
                    Uses 'crate-hashes.json' in the same directory as the Cargo.nix output by default."
        )]
        crate_hashes: Option<PathBuf>,

        #[arg(
            short = 'r',
            long = "registry-hashes",
            help = "The path to the registry hash cache file. \
                    Uses 'registry-hashes.json' in the same directory as the Cargo.nix output by default."
        )]
        registry_hashes: Option<PathBuf>,

        // Mostly useful for testing
        #[arg(
            long = "no-cargo-lock-checksums",
            help = "(FOR TESTING) Do not use checksums from Cargo.lock."
        )]
        no_cargo_lock_checksums: bool,

        #[arg(
            long = "dont-read-crate-hashes",
            help = "(FOR TESTING) Do not read crate-hashes file. \
                    If there are any prefetches, their hashes will still be written into crate-hashes.json."
        )]
        dont_read_crate_hashes: bool,

        #[arg(
            long = "crate-metadata",
            help = "Forward package metadata that is not needed for building \
                    (description, license, repository, homepage) into the output, e.g. for SBOM generators. \
                    Can also be enabled with \"crateMetadata\": true in crate2nix-generate.json."
        )]
        crate_metadata: bool,

        #[arg(
            long = "no-embed-lib",
            help = "Don't embed crate2nix's Nix library in Cargo.nix: Cargo.nix then takes it \
                    as its crate2nixLib argument (e.g. crate2nix.lib of crate2nix's flake). \
                    Can also be set with \"embedLib\": false in crate2nix-generate.json."
        )]
        no_embed_lib: bool,

        #[arg(
            long = "locked",
            overrides_with = "no_locked",
            help = "Pass --locked to cargo metadata so Cargo.lock is required to be up to date (default)."
        )]
        locked: bool,

        #[arg(
            long = "no-locked",
            overrides_with = "locked",
            help = "Do not pass --locked to cargo metadata, which may then create or update Cargo.lock."
        )]
        no_locked: bool,

        #[arg(
            long = "no-crate2nix-lib-default",
            help = "With --no-embed-lib: don't write the store path of this crate2nix's \
                    Nix library (if it was built with Nix) as the default of \
                    the crate2nixLib argument, e.g. for a Cargo.nix kept in a repository, \
                    which then doesn't depend on the crate2nix build. \
                    Can also be set with \"crate2nixLibDefault\": false in crate2nix-generate.json."
        )]
        no_crate2nix_lib_default: bool,

        #[arg(
            long = "crate2nix-lib-path",
            value_name = "NIX_PATH",
            conflicts_with = "no_crate2nix_lib_default",
            help = "With --no-embed-lib: the directory of crate2nix's Nix library (with lib.nix), \
                    as a Nix path relative to the output file, for the default of the \
                    crate2nixLib argument, e.g. for a Cargo.nix in a repository that also \
                    contains crate2nix: ../crate2nix/crate2nix/templates/nix/crate2nix"
        )]
        crate2nix_lib_path: Option<String>,

        #[arg(
            long = "format",
            help = "Output format: 'nix' (default, generates Cargo.nix) or 'json' \
                    (pre-resolved JSON with platform conditions preserved as strings).",
            default_value = "nix"
        )]
        format: String,

        /// Replaces the default help flag, whose `-h` would clash with `--crate-hashes`.
        #[arg(long = "help", action = ArgAction::Help, help = "Print help")]
        #[serde(skip)]
        help: Option<bool>,
    },

    #[command(name = "source", about = "Support for managing out-of-tree sources.")]
    Source {
        #[arg(
            short = 'c',
            long = "config",
            value_name = "FILE",
            help = "The path to the settings of `crate2nix generate`. \
                    Default: ./crate2nix-generate.json, or the deprecated ./crate2nix.json \
                    if only that exists."
        )]
        crate2nix_json: Option<PathBuf>,

        #[command(subcommand)]
        command: SourceCommands,
    },

    #[command(
        name = "completions",
        about = "Generates auto-completions for the shell."
    )]
    Completions {
        #[arg(
            short = 's',
            long = "shell",
            help = "The shell to generate completions for. Specify 'invalid' to get a list of possibilities.",
            default_value = "bash"
        )]
        shell: String,

        #[arg(
            short = 'o',
            long = "output",
            help = "The path of the output directory.",
            default_value = "."
        )]
        output: PathBuf,
    },
}

#[derive(Debug, Subcommand, Deserialize, Serialize)]
pub enum SourceCommands {
    #[command(name = "add", about = "Adds source, prefetching it if when necessary.")]
    Add {
        #[command(subcommand)]
        command: SourceAddingCommands,
    },
    #[command(name = "remove", about = "Removes source.")]
    Remove {
        #[arg(long = "name", help = "The name of the source to remove.")]
        name: String,
    },
    #[command(name = "list", about = "Lists all sources.")]
    List,

    #[command(
        name = "fetch",
        about = "Fetch all sources with nix.\n\
                 This is usually called automatically and mostly useful for testing."
    )]
    Fetch,
    #[command(
        name = "generate",
        about = "Generate crate2nix-sources.nix.\n\
                 This is usually called automatically and mostly useful for testing."
    )]
    Generate,
}

impl SourceCommands {
    pub fn execute(self, crate2nix_json: &Path) -> Result<(), Error> {
        match self {
            SourceCommands::Add { command, .. } => command.execute(crate2nix_json),
            SourceCommands::List => {
                let config = Config::read_from_or_default(crate2nix_json)?;
                config.print_sources();
                Ok(())
            }
            SourceCommands::Remove { name } => {
                let mut config = Config::read_from_or_default(crate2nix_json)?;
                if config.sources.is_empty() {
                    eprintln!(
                        "No sources configured in {}.",
                        crate2nix_json.to_string_lossy()
                    );
                } else {
                    let removed = config.sources.remove(&name);
                    if let Some(removed) = removed {
                        config.write_to(crate2nix_json)?;
                        eprintln!("Removed source\n\t{}", removed);
                    } else {
                        eprintln!("Source '{}' not found among the following sources.\n", name);
                        config.print_sources();
                    }
                }
                Ok(())
            }
            SourceCommands::Fetch => {
                let sources = crate2nix::sources::FetchedSources::new(crate2nix_json);
                let output = sources.fetch()?;
                println!("Fetched sources into {}", output.to_string_lossy());
                Ok(())
            }
            SourceCommands::Generate => {
                let sources = crate2nix::sources::FetchedSources::new(crate2nix_json);
                sources.regenerate_sources_nix()
            }
        }
    }
}

#[derive(Debug, Subcommand, Deserialize, Serialize)]
pub enum SourceAddingCommands {
    #[command(name = "cratesIo", about = "Adds source from crates.io.")]
    CratesIo {
        #[arg(
            long = "name",
            help = "Use this source name instead of the crate name.\n\
                    The source name is used as a workspaceMember name."
        )]
        name: Option<String>,

        #[arg(help = "The crate name on crates.io.")]
        crate_name: String,

        #[arg(help = "The full version of the crate.")]
        crate_version: Version,
    },

    #[command(
        name = "git",
        about = "Adds git source.\n\
                 \n\
                 If you want auto-update support, consider using the \"nix\" source type\n\
                 and manage the sources with niv.\n\
                 \n\
                 See https://github.com/nmattia/niv."
    )]
    Git {
        #[arg(
            long = "name",
            help = "Use this source name instead of the last URL path segment without '.git'.\n\
                    The source name is used as a workspaceMember name."
        )]
        name: Option<String>,

        /// The URL of the git repository.
        ///
        /// E.g. https://github.com/kolloch/crate2nix.git
        url: url::Url,

        #[arg(long = "rev", help = "The git revision hash.")]
        rev: String,
        #[arg(
            long = "subdirectory",
            help = "The directory of the crate (or workspace) to build in the source,\n\
                    relative to its root, if its Cargo.toml is not at the root."
        )]
        subdirectory: Option<String>,
    },

    #[command(
        name = "nix",
        about = "Adds nix attribute from a file as source.\n\
                 E.g. crate2nix source add --import nix/sources.nix my_crate.\n\
                 \n\
                 This is the most flexible source type.\n\
                 Works well with tools like niv which support easy updating.",
        // We need either an `--import` or a `--package`.
        group = ArgGroup::new("file").required(true),
        // We need an explicit `--name` or an `attr` to derive the name from.
        group = ArgGroup::new("some_name").multiple(true).required(true),
    )]
    Nix {
        #[arg(
            long,
            help = "The name of this source \n\
                    if you do not want to use the last element of the attribute path.",
            group = "some_name"
        )]
        name: Option<String>,

        #[arg(long, group = "file", help = "A path to `import` in nix.")]
        import: Option<String>,

        #[arg(
            long,
            group = "file",
            help = "A path to call with `pkgs.callPackage` in nix."
        )]
        package: Option<String>,

        #[arg(
            help = "The attribute path that leads to the source derivation.",
            group = "some_name"
        )]
        attr: Option<String>,
        #[arg(
            long = "subdirectory",
            help = "The directory of the crate (or workspace) to build in the source,\n\
                    relative to its root, if its Cargo.toml is not at the root."
        )]
        subdirectory: Option<String>,
    },
}

impl SourceAddingCommands {
    pub fn execute(self, crate2nix_json: &Path) -> Result<(), Error> {
        let (name, source) = match self {
            SourceAddingCommands::CratesIo {
                name,
                crate_name,
                crate_version,
            } => {
                let source = crate2nix::sources::crates_io_source(crate_name, crate_version)?;
                (name, source)
            }
            SourceAddingCommands::Git {
                name,
                url,
                rev,
                subdirectory,
            } => {
                let source =
                    crate2nix::sources::git_io_source_in_subdirectory(url, rev, subdirectory)?;
                (name, source)
            }
            SourceAddingCommands::Nix {
                name,
                import,
                package,
                attr,
                subdirectory,
            } => {
                if let Some(subdirectory) = &subdirectory {
                    crate2nix::config::check_subdirectory(subdirectory)?;
                }
                let file = match (import, package) {
                    (Some(import), _) => NixFile::Import(import),
                    (_, Some(package)) => NixFile::Package(package),
                    _ => unreachable!("no file argument given"),
                };

                (
                    name,
                    crate2nix::config::Source::Nix {
                        file,
                        attr,
                        subdirectory,
                    },
                )
            }
        };
        let mut config = Config::read_from_or_default(crate2nix_json)?;
        let old_source = config.upsert_source(name, source.clone());
        config.write_to(crate2nix_json)?;
        match old_source {
            Some(old_source) => {
                eprintln!(
                    "Updated existing source\n\t{}\nto\n\t{}",
                    old_source, source
                );
            }
            None => {
                eprintln!("Added new source: {}", source);
            }
        }
        Ok(())
    }
}

/// The settings of `crate2nix generate` given with `-c`, or the ones in the
/// current directory.
fn resolve_generate_json(explicit: Option<PathBuf>) -> Result<PathBuf, Error> {
    match explicit {
        Some(path) => Ok(path),
        None => crate2nix::config::generate_json_in(Path::new(".")),
    }
}

/// Refuse to overwrite a JSON file that wasn't generated by crate2nix.
fn check_generated_json(path: impl AsRef<Path>) -> Result<(), Error> {
    let path = path.as_ref();
    if !path.exists() {
        return Ok(());
    }

    let contents = std::fs::read_to_string(path)?;
    if !contents.contains("@generated by crate2nix") {
        bail!(
            "Cowardly refusing to overwrite {} without generated marker.",
            path.to_string_lossy()
        );
    }
    Ok(())
}

fn main() -> anyhow::Result<()> {
    let opt = Opt::parse();
    match opt {
        Opt::Generate {
            crate2nix_json,
            mut cargo_toml,
            output: opt_output,
            nixpkgs_path,
            crate_hashes,
            registry_hashes,
            all_features,
            default_features,
            no_default_features,
            features,
            no_cargo_lock_checksums,
            dont_read_crate_hashes,
            crate_metadata,
            no_embed_lib,
            locked: _,
            no_locked,
            no_crate2nix_lib_default,
            crate2nix_lib_path,
            format,
            help: _,
        } => {
            let crate2nix_json = resolve_generate_json(crate2nix_json)?;
            let config = crate2nix::config::Config::read_from_or_default(&crate2nix_json)?;

            if !config.sources.is_empty() {
                let fetched_sources = crate2nix::sources::FetchedSources::new(&crate2nix_json);
                let cargo_tomls = fetched_sources.get_cargo_tomls()?;
                cargo_toml.extend(cargo_tomls);
            }

            if cargo_toml.is_empty() {
                cargo_toml.push("./Cargo.toml".into());
            }

            let output: PathBuf = opt_output
                .map(|v| Ok(v) as Result<_, Error>)
                .unwrap_or_else(|| {
                    if format == "json" {
                        check_generated_json(DEFAULT_JSON_OUTPUT)?;
                        Ok(DEFAULT_JSON_OUTPUT.into())
                    } else {
                        crate2nix::render::check_generated_by_crate2nix(DEFAULT_OUTPUT)?;
                        Ok(DEFAULT_OUTPUT.into())
                    }
                })?;

            let crate_hashes_json = crate_hashes.unwrap_or_else(|| {
                output
                    .parent()
                    .expect("Cargo.nix has parent")
                    .join("crate-hashes.json")
            });

            let registry_hashes_json = registry_hashes.unwrap_or_else(|| {
                output
                    .parent()
                    .expect("Cargo.nix has parent")
                    .join("registry-hashes.json")
            });

            let generate_info = crate2nix::GenerateInfo::default();

            let feature_metadata_options = || {
                let mut options = Vec::new();

                if [all_features, default_features, no_default_features]
                    .iter()
                    .filter(|x| **x)
                    .count()
                    > 1
                {
                    bail!(
                        "Please specify at most one of \
                         --all-features, --no-default-features and --default-features."
                    )
                }

                // "cargo metadata" will default to the "default features".
                // crate2nix defaults to "--all-features" since this allows users to choose
                // any set of features at evaluation time.
                let all_features = !no_default_features && !default_features;
                if no_default_features {
                    options.push("--no-default-features".to_string());
                } else if !default_features {
                    assert!(all_features);
                    options.push("--all-features".to_string());
                }

                if !features.is_empty() {
                    if all_features {
                        bail!(
                            "You specified --features but --all-features was already selected. \
                               Use --no-default-features or --default-features to only select \
                               some features as a basis and then use --features to add additional \
                               features on top."
                        )
                    }
                    options.push("--features".to_string());
                    options.push(features.join(" "));
                }

                Ok(options)
            };

            config.check_no_base_config()?;
            let embed_lib = !no_embed_lib && config.embed_lib.unwrap_or(true);
            if !embed_lib && format == "json" {
                eprintln!(
                    "warning: --no-embed-lib (or \"embedLib\": false in crate2nix-generate.json) has no \
                     effect with --format json: lib/build-from-json.nix always uses \
                     crate2nix's library."
                );
            }
            if embed_lib
                && (no_crate2nix_lib_default || config.crate2nix_lib_default == Some(false))
            {
                eprintln!(
                    "warning: --no-crate2nix-lib-default (or \"crate2nixLibDefault\" in \
                     crate2nix-generate.json) has no effect without --no-embed-lib."
                );
            }

            if embed_lib && crate2nix_lib_path.is_some() {
                eprintln!(
                    "warning: --crate2nix-lib-path has no effect without --no-embed-lib \
                     (or \"embedLib\": false in crate2nix-generate.json)."
                );
            }
            let crate2nix_lib_path = crate2nix_lib_path
                .map(|path| crate2nix::render::check_nix_path(&path))
                .transpose()?;

            let generate_config = crate2nix::GenerateConfig {
                cargo_toml,
                output: output.clone(),
                nixpkgs_path,
                crate_hashes_json,
                registry_hashes_json,
                other_metadata_options: feature_metadata_options()?,
                use_cargo_lock_checksums: !no_cargo_lock_checksums,
                read_crate_hashes: !dont_read_crate_hashes,
                crate_metadata: crate_metadata || config.crate_metadata,
                generate_json: Some(crate2nix_json.clone()),
                embed_lib,
                crate2nix_lib_default: !no_crate2nix_lib_default
                    && config.crate2nix_lib_default.unwrap_or(true),
                crate2nix_lib_path,
                locked: !no_locked,
            };
            let build_info = crate2nix::BuildInfo::for_config(&generate_info, &generate_config)?;

            match format.as_str() {
                "json" => {
                    let resolved = crate2nix::json_output::to_resolved_workspace(&build_info);
                    let json = serde_json::to_string_pretty(&resolved)?;
                    std::fs::write(&output, json)?;
                    eprintln!("Generated {} successfully.", output.to_string_lossy());
                }
                "nix" => {
                    render::CARGO_NIX.write_to_file(&output, &build_info)?;
                }
                _ => bail!("Unknown format '{}'. Use 'nix' or 'json'.", format),
            }
        }
        Opt::Completions { shell, output } => {
            let shell = <Shell as ValueEnum>::from_str(&shell, true).map_err(|_| {
                let valid: Vec<String> = Shell::value_variants()
                    .iter()
                    .map(|s| s.to_string())
                    .collect();
                anyhow::format_err!("[valid values: {}]", valid.join(", "))
            })?;
            clap_complete::generate_to(shell, &mut Opt::command(), env!("CARGO_PKG_NAME"), output)?;
        }
        Opt::Source {
            crate2nix_json,
            command,
        } => {
            let crate2nix_json = resolve_generate_json(crate2nix_json)?;
            command.execute(&crate2nix_json)?;
        }
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn verify_cli() {
        Opt::command().debug_assert();
    }

    #[test]
    fn generate_locked_and_no_locked_last_wins() {
        let parse_locked = |extra: &[&str]| -> bool {
            let mut args = vec!["crate2nix", "generate"];
            args.extend_from_slice(extra);
            match Opt::try_parse_from(args).unwrap() {
                Opt::Generate { no_locked, .. } => !no_locked,
                other => panic!("expected Generate, got {other:?}"),
            }
        };

        assert!(parse_locked(&[]));
        assert!(parse_locked(&["--locked"]));
        assert!(!parse_locked(&["--no-locked"]));
        assert!(parse_locked(&["--no-locked", "--locked"]));
        assert!(!parse_locked(&["--locked", "--no-locked"]));
    }

    #[test]
    fn generate_short_h_is_crate_hashes() {
        // As used by tools.nix.
        let opt = Opt::try_parse_from([
            "crate2nix",
            "generate",
            "-f",
            "./Cargo.toml",
            "-c",
            "crate2nix-generate.json",
            "-o",
            "Cargo-generated.nix",
            "-h",
            "crate-hashes.json",
            "--no-default-features",
            "--features",
            "a",
            "b",
        ])
        .unwrap();
        match opt {
            Opt::Generate {
                cargo_toml,
                crate_hashes,
                features,
                no_default_features,
                ..
            } => {
                assert_eq!(cargo_toml, vec![PathBuf::from("./Cargo.toml")]);
                assert_eq!(crate_hashes, Some(PathBuf::from("crate-hashes.json")));
                assert_eq!(features, vec!["a".to_string(), "b".to_string()]);
                assert!(no_default_features);
            }
            other => panic!("unexpected {:?}", other),
        }
    }
}
