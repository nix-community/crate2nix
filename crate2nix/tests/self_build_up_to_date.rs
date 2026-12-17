use anyhow::{bail, format_err, Error};
use colored_diff::PrettyDifference;
use crate2nix::{nix_build::dump_with_lines, render, BuildInfo, GenerateConfig, GenerateInfo};
use serde::Deserialize;
use serde::Serialize;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::str::FromStr;

/// The library for the checked-in `Cargo.nix` files, relative to them: as in
/// `regenerate_cargo_nix.sh`, they don't embed it.
const SELF_LIB_PATH: &str = "./templates/nix/crate2nix";
const SAMPLE_LIB_PATH: &str = "../../crate2nix/templates/nix/crate2nix";

fn no_embed_lib_args(lib_path: &str) -> Vec<String> {
    ["--no-embed-lib", "--crate2nix-lib-path", lib_path]
        .iter()
        .map(|s| s.to_string())
        .collect()
}

#[test]
fn self_up_to_date() {
    let metadata = BuildInfo::for_config(
        &GenerateInfo {
            crate2nix_arguments: [
                "generate",
                "-n",
                "../nix/nixpkgs.nix",
                "-f",
                "./crate2nix/Cargo.toml",
                "-o",
                "./crate2nix/Cargo.nix",
            ]
            .iter()
            .map(|s| s.to_string())
            .chain(no_embed_lib_args(SELF_LIB_PATH))
            .collect(),
            ..GenerateInfo::default()
        },
        &GenerateConfig {
            cargo_toml: vec![PathBuf::from("./Cargo.toml")],
            output: PathBuf::from("./Cargo.nix"),
            nixpkgs_path: "../nix/nixpkgs.nix".to_string(),
            crate_hashes_json: PathBuf::from("./crate-hashes.json"),
            other_metadata_options: vec!["--all-features".into()],
            use_cargo_lock_checksums: true,
            read_crate_hashes: true,
            registry_hashes_json: PathBuf::from("./registry-hashes.json"),
            crate_metadata: false,
            generate_json: None,
            embed_lib: false,
            crate2nix_lib_default: true,
            crate2nix_lib_path: Some(SELF_LIB_PATH.to_string()),
            locked: true,
        },
    )
    .unwrap();
    let rerendered_default_nix = render::CARGO_NIX.render(&metadata).unwrap();
    let actual_default_nix = std::fs::read_to_string("./Cargo.nix").unwrap();
    assert_eq!(
        actual_default_nix,
        rerendered_default_nix,
        "Pregenerated build files differ, please rerun ./regenerate_cargo_nix.sh.\n{}",
        PrettyDifference {
            actual: &actual_default_nix,
            expected: &rerendered_default_nix
        }
    );

    if contains_forbidden_strings(&rerendered_default_nix) {
        dump_with_lines("./Cargo.nix").unwrap();
        panic!("Build file contains forbidden strings.");
    }
}

#[test]
fn pregenerated_up_to_date() {
    let test_configs = get_test_configs().expect("while running instantiate");
    for test_config in test_configs {
        match test_config.pregenerated_build {
            Some(pregenerated_build) => {
                let cargo_nix = PathBuf::from_str(&pregenerated_build)
                    .expect("pregeneratedBuild must be valid path");
                let project_dir = cargo_nix.parent().expect("Cargo.nix must be in directory");
                // Without a Cargo.toml, the Cargo.nix is generated from the
                // out-of-tree sources of its crate2nix-generate.json, which
                // need to be fetched first. regenerate_cargo_nix.sh (and the
                // check for uncommitted changes in run_tests.sh) covers them.
                if has_only_out_of_tree_sources(project_dir) {
                    println!(
                        "Skipping {} without Cargo.toml (out-of-tree sources)",
                        test_config.name
                    );
                    continue;
                }
                assert_up_to_date(project_dir);
            }
            None => println!("Skipping not pregenerated {}", test_config.name),
        }
    }
}

// Whether the project has no Cargo.toml but out-of-tree sources in its
// crate2nix-generate.json. A missing Cargo.toml without such sources still
// fails in `assert_up_to_date`.
fn has_only_out_of_tree_sources(project_dir: &Path) -> bool {
    let dir = PathBuf::from("../").join(project_dir);
    if dir.join("Cargo.toml").exists() {
        return false;
    }
    let config_file = crate2nix::config::generate_json_in(&dir)
        .expect("while looking for crate2nix-generate.json");
    let config = crate2nix::config::Config::read_from_or_default(&config_file)
        .expect("while reading crate2nix-generate.json");
    !config.sources.is_empty()
}

// Assert that the pregenerated build files are up to date, i.e.
// the current code would result in the same build file.
fn assert_up_to_date(project_dir: &Path) {
    let cargo_toml = project_dir.join("Cargo.toml");
    let output = project_dir.join("Cargo.nix");
    println!("Checking pregenerated {}", output.to_str().unwrap());
    // Like regenerate_cargo_nix.sh, use the project's crate2nix-generate.json
    // (or the deprecated crate2nix.json) if it has one.
    let crate2nix_json =
        crate2nix::config::generate_json_in(&PathBuf::from("../").join(project_dir))
            .expect("while looking for crate2nix-generate.json")
            .strip_prefix("../")
            .expect("in ../")
            .to_path_buf();
    let crate2nix_json_args: Vec<String> = if PathBuf::from("../").join(&crate2nix_json).exists() {
        vec![
            "-c".to_string(),
            crate2nix_json.to_str().unwrap().to_string(),
        ]
    } else {
        vec![]
    };
    let project_config = crate2nix::config::Config::read_from_or_default(
        &PathBuf::from("../").join(&crate2nix_json),
    )
    .expect("while reading crate2nix-generate.json");
    let config = GenerateConfig {
        cargo_toml: vec![PathBuf::from("../").join(cargo_toml.clone())],
        output: PathBuf::from("../").join(output.clone()),
        nixpkgs_path: "<nixpkgs>".to_string(),
        crate_hashes_json: PathBuf::from("../")
            .join(project_dir)
            .join("./crate-hashes.json"),
        other_metadata_options: vec!["--all-features".into()],
        use_cargo_lock_checksums: true,
        read_crate_hashes: true,
        registry_hashes_json: PathBuf::from("../")
            .join(project_dir)
            .join("./registry-hashes.json"),
        crate_metadata: project_config.crate_metadata,
        generate_json: None,
        embed_lib: false,
        crate2nix_lib_default: true,
        crate2nix_lib_path: Some(SAMPLE_LIB_PATH.to_string()),
        locked: true,
    };
    let metadata = BuildInfo::for_config(
        &GenerateInfo {
            crate2nix_arguments: [
                "generate",
                "-f",
                cargo_toml.to_str().unwrap(),
                "-o",
                output.to_str().unwrap(),
            ]
            .iter()
            .map(|s| s.to_string())
            .chain(crate2nix_json_args)
            .chain(no_embed_lib_args(SAMPLE_LIB_PATH))
            .collect(),
            ..GenerateInfo::default()
        },
        &config,
    )
    .unwrap();
    let rerendered_default_nix = render::CARGO_NIX.render(&metadata).unwrap();
    let actual_default_nix = std::fs::read_to_string(&config.output).unwrap();

    assert_eq!(
        actual_default_nix,
        rerendered_default_nix,
        "Pregenerated build files differ, please rerun ./regenerate_cargo_nix.sh.\n{}",
        PrettyDifference {
            actual: &actual_default_nix,
            expected: &rerendered_default_nix
        }
    );

    if contains_forbidden_strings(&rerendered_default_nix) {
        dump_with_lines("./Cargo.nix").unwrap();
        panic!("Build file contains forbidden strings.");
    }
}

/// Whether a generated `Cargo.nix` contains paths of the machine that
/// generated it: a home directory or sources in `$CARGO_HOME`. (`.cargo`
/// alone is fine: `Cargo.nix` reads `.cargo/config.toml` with
/// `dotCargoConfig = true`.)
fn contains_forbidden_strings(cargo_nix: &str) -> bool {
    cargo_nix.contains(" /home/")
        || cargo_nix.contains(".cargo/registry")
        || cargo_nix.contains(".cargo/git")
}

#[derive(Debug, Serialize, Deserialize)]
struct TestConfig {
    name: String,
    #[serde(rename = "pregeneratedBuild")]
    pregenerated_build: Option<String>,
}

fn get_test_configs() -> Result<Vec<TestConfig>, Error> {
    let output = Command::new("nix")
        .args(["eval", "--json", "-f", "../tests.nix", "buildTestConfigs"])
        .output()
        .map_err(|e| format_err!("while spawning nix: {}", e))?;
    if !output.status.success() {
        std::io::stdout().write_all(&output.stdout)?;
        std::io::stderr().write_all(&output.stderr)?;
        bail!(
            "nix-instantiate\n=> exited with: {}",
            output.status.code().unwrap_or(-1)
        );
    }

    let json_string = String::from_utf8(output.stdout)
        .map_err(|_e| format_err!("output of nix-instantiate is not UTF8!"))?;

    Ok(serde_json::from_str(&json_string)?)
}

/// A `Cargo.nix` generated without embedding crate2nix's library
/// (`--no-embed-lib`) has crate data that refers to the library's functions
/// through `internal`: with a crate of every kind of source, it must not use
/// any name that is only defined in the library (an undefined variable is an
/// error when parsing).
#[test]
fn no_embed_lib_parses_with_all_sources() {
    let config = GenerateConfig {
        cargo_toml: vec![PathBuf::from("./Cargo.toml")],
        output: PathBuf::from("./Cargo.nix"),
        nixpkgs_path: "../nix/nixpkgs.nix".to_string(),
        crate_hashes_json: PathBuf::from("./crate-hashes.json"),
        other_metadata_options: vec!["--all-features".into()],
        use_cargo_lock_checksums: true,
        read_crate_hashes: true,
        registry_hashes_json: PathBuf::from("./registry-hashes.json"),
        crate_metadata: false,
        generate_json: None,
        embed_lib: false,
        crate2nix_lib_default: false,
        crate2nix_lib_path: None,
        locked: true,
    };
    let build_info = BuildInfo::for_config(&GenerateInfo::default(), &config).unwrap();

    // Crates of crate2nix itself are from crates.io and local; give some
    // of them the other kinds of sources.
    let sha256 = "0".repeat(52);
    let mut json = serde_json::to_value(&build_info).unwrap();
    let crates = json["crates"].as_array_mut().unwrap();
    assert!(crates.len() >= 4);
    crates[0]["source"] = serde_json::json!({ "Registry": {
        "registry": "https://registry.example.com/index",
        "name": "example",
        "version": "1.0.0",
        "sha256": sha256,
    }});
    crates[1]["source"] = serde_json::json!({ "Git": {
        "url": "https://example.com/example.git",
        "rev": "0000000000000000000000000000000000000000",
        "ref": null,
        "sha256": sha256,
    }});
    crates[2]["source"] = serde_json::json!({ "Nix": {
        "file": { "import": "./example.nix" },
        "attr": "example",
    }});
    crates[3]["source"] = serde_json::json!({ "Nix": {
        "file": { "package": "./example.nix" },
        "attr": null,
    }});
    json["registries"] = serde_json::json!({ "https://registry.example.com/index": sha256 });
    let build_info: BuildInfo = serde_json::from_value(json).unwrap();

    let rendered = render::CARGO_NIX.render(&build_info).unwrap();
    assert!(
        rendered.contains("registryUrl")
            && rendered.contains("pkgs.fetchgit")
            && rendered.contains("./example.nix"),
        "not all sources rendered"
    );
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("Cargo.nix");
    std::fs::write(&file, &rendered).unwrap();
    let output = match Command::new("nix-instantiate")
        .arg("--parse")
        .arg(&file)
        .output()
    {
        Ok(output) => output,
        Err(e) => {
            eprintln!("Skipping the parse check, no nix-instantiate: {}", e);
            return;
        }
    };
    assert!(
        output.status.success(),
        "The Cargo.nix without the embedded library doesn't parse:\n{}",
        String::from_utf8_lossy(&output.stderr)
    );
}
