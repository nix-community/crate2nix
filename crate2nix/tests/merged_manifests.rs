//! `crate2nix generate` with several manifests (`-f ws/Cargo.toml -f
//! ext/Cargo.toml`), where `ext` is a path dependency of `ws` and its own
//! workspace: the output must not depend on the order of the manifests.

use crate2nix::{BuildInfo, GenerateConfig, GenerateInfo};
use std::path::Path;

/// The `BuildInfo` for the manifests `<dir>/<name>/Cargo.toml`, in order.
fn build_info(dir: &str, manifests: &[&str], metadata_options: &[&str]) -> BuildInfo {
    let dir = Path::new("../sample_projects").join(dir);
    let hashes = tempfile::tempdir().unwrap();
    let config = GenerateConfig {
        cargo_toml: manifests
            .iter()
            .map(|manifest| dir.join(manifest).join("Cargo.toml"))
            .collect(),
        output: dir.join("Cargo.nix"),
        nixpkgs_path: "<nixpkgs>".to_string(),
        crate_hashes_json: hashes.path().join("crate-hashes.json"),
        other_metadata_options: metadata_options.iter().map(|o| o.to_string()).collect(),
        use_cargo_lock_checksums: true,
        read_crate_hashes: true,
        registry_hashes_json: hashes.path().join("registry-hashes.json"),
        crate_metadata: false,
        generate_json: None,
        embed_lib: true,
        crate2nix_lib_default: true,
    };
    let build_info = BuildInfo::for_config(&GenerateInfo::default(), &config).unwrap();
    hashes.close().unwrap();
    build_info
}

/// The names of the dependencies of a kind of a crate, with their package
/// IDs and targets.
fn dependencies(
    build_info: &BuildInfo,
    crate_name: &str,
    kind: &str,
) -> Vec<(String, String, Option<String>)> {
    let krate = build_info
        .crates
        .iter()
        .find(|c| c.crate_name == crate_name)
        .unwrap_or_else(|| panic!("no crate {}", crate_name));
    let dependencies = match kind {
        "normal" => &krate.dependencies,
        "dev" => &krate.dev_dependencies,
        _ => unreachable!(),
    };
    dependencies
        .iter()
        .map(|d| {
            (
                d.name.clone(),
                d.package_id.repr.clone(),
                d.target.as_ref().map(|t| t.to_string()),
            )
        })
        .collect()
}

fn dep(name: &str, target: Option<&str>) -> (String, String, Option<String>) {
    (name.to_string(), name.to_string(), target.map(String::from))
}

/// `ext`, a member, gets its dev-dependencies (a target-specific one too)
/// from its own `cargo metadata`, and the optional `opt` that only `ws`
/// enables from `ws`'s, with all features and with the default features.
#[test]
fn members_get_their_dev_dependencies_and_the_consumers_dependencies() {
    for metadata_options in [&["--all-features"][..], &[]] {
        for order in [["ws", "ext"], ["ext", "ws"]] {
            let context = format!("{:?} {:?}", order, metadata_options);
            let build_info = build_info("multiple_manifests", &order, metadata_options);

            assert_eq!(
                build_info.workspace_members.keys().collect::<Vec<_>>(),
                ["ext", "ws"],
                "{}",
                context
            );
            assert_eq!(
                dependencies(&build_info, "ext", "dev"),
                [dep("devonly", None), dep("tdev", Some("cfg(unix)"))],
                "{}",
                context
            );
            assert_eq!(
                dependencies(&build_info, "ext", "normal"),
                [dep("opt", None)],
                "{}",
                context
            );
            let crates: Vec<_> = build_info
                .crates
                .iter()
                .map(|c| c.crate_name.as_str())
                .collect();
            assert_eq!(
                crates,
                ["devonly", "ext", "opt", "tdev", "ws"],
                "{}",
                context
            );
        }
    }
}

/// `ws/Cargo.lock` locks `itoa 1.0.10`, `ext/Cargo.lock` `itoa 1.0.11`. `ext`
/// gets `ws`'s version, which `ws` passes to it.
#[test]
fn members_get_the_versions_of_the_consumer() {
    for order in [["ws", "ext"], ["ext", "ws"]] {
        let build_info = build_info(
            "multiple_manifests_lock_versions",
            &order,
            &["--all-features"],
        );
        let itoa = |crate_name| {
            dependencies(&build_info, crate_name, "normal")
                .into_iter()
                .find(|(name, _, _)| name == "itoa")
                .map(|(_, package_id, _)| package_id)
                .unwrap()
        };
        assert_eq!(itoa("ws"), "itoa 1.0.10", "{:?}", order);
        assert_eq!(itoa("ext"), "itoa 1.0.10", "{:?}", order);
    }
}
