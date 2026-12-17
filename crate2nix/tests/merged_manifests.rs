//! `crate2nix generate` with several manifests (`-f ws/Cargo.toml -f
//! ext/Cargo.toml`), where `ext` is a path dependency of `ws` and its own
//! workspace: the output must not depend on the order of the manifests, and
//! all crates must use the versions of `ws`'s resolve.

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
        crate2nix_lib_path: None,
        locked: true,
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
/// and the optional `opt2` that its default features enable from its own
/// `cargo metadata`, and the optional `opt` that only `ws` enables from
/// `ws`'s, with all features and with the default features.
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
                [dep("opt", None), dep("opt2", None)],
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
                ["devonly", "ext", "opt", "opt2", "tdev", "ws"],
                "{}",
                context
            );
        }
    }
}

/// `ws/Cargo.lock` locks `itoa 1.0.10`, `ext/Cargo.lock` `itoa 1.0.11`.
/// `ext`, its dependency `bar` and its dev-dependency `devhelper` get `ws`'s
/// version, as `ws` passes an `itoa::Buffer` to `ext`, which passes it on to
/// `bar`, and `ext`'s tests pass one to `devhelper`.
///
/// Both lock `memchr 2.8.4`, but only `ext`'s tests enable its feature
/// `logging`, and with it its optional `log`: `memchr` gets `log` from
/// `ext`'s resolve.
#[test]
fn all_crates_get_the_versions_of_the_consumer() {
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
        for crate_name in ["ws", "ext", "bar", "devhelper"] {
            assert_eq!(
                itoa(crate_name),
                "itoa 1.0.10",
                "{} {:?}",
                crate_name,
                order
            );
        }
        assert_eq!(
            dependencies(&build_info, "memchr", "normal")
                .into_iter()
                .map(|(name, _, _)| name)
                .collect::<Vec<_>>(),
            ["log"],
            "{:?}",
            order
        );
        let crates: Vec<_> = build_info
            .crates
            .iter()
            .map(|c| (c.crate_name.as_str(), c.version.to_string()))
            .collect();
        assert_eq!(
            crates,
            [
                ("bar", "0.1.0".to_string()),
                ("devhelper", "0.1.0".to_string()),
                ("ext", "0.1.0".to_string()),
                ("itoa", "1.0.10".to_string()),
                ("log", "0.4.35".to_string()),
                ("memchr", "2.8.4".to_string()),
                ("ws", "0.1.0".to_string()),
            ],
            "{:?}",
            order
        );
    }
}

/// With `u`, which resolves `bar` with `itoa 1.0.9`, first, `ext`'s closure has
/// two versions of `itoa`: its dev-dependency `devhelper` gets the nearer one,
/// `ext`'s own `itoa 1.0.10`.
#[test]
fn brought_in_crates_get_the_nearest_version() {
    let build_info = build_info(
        "multiple_manifests_lock_versions",
        &["u", "ws", "ext"],
        &["--all-features"],
    );
    for (crate_name, itoa) in [
        ("u", "itoa 1.0.9"),
        ("bar", "itoa 1.0.9"),
        ("ws", "itoa 1.0.10"),
        ("ext", "itoa 1.0.10"),
        ("devhelper", "itoa 1.0.10"),
    ] {
        let package_id = dependencies(&build_info, crate_name, "normal")
            .into_iter()
            .find(|(name, _, _)| name == "itoa")
            .map(|(_, package_id, _)| package_id);
        assert_eq!(package_id.as_deref(), Some(itoa), "{}", crate_name);
    }
}

/// `actix-router` requires `bytestring = ">=0.1.5, <2"`, which `u` resolves to
/// `0.1.5` and `w` to `1.6.1`: it depends on the first manifest's only, and
/// generating doesn't fail with an ambiguous match.
#[test]
fn a_ranged_requirement_gets_one_package() {
    for (order, bytestring) in [
        (["u", "w"], "bytestring 0.1.5"),
        (["w", "u"], "bytestring 1.6.1"),
    ] {
        let build_info = build_info("multiple_manifests_ranged_req", &order, &["--all-features"]);
        let deps: Vec<String> = dependencies(&build_info, "actix-router", "normal")
            .into_iter()
            .filter(|(name, _, _)| name == "bytestring")
            .map(|(_, package_id, _)| package_id)
            .collect();
        assert_eq!(deps, [bytestring], "{:?}", order);
    }
}

/// The output doesn't depend on the order of hash maps, which differs between
/// runs.
#[test]
fn the_output_is_deterministic() {
    for (dir, order) in [
        ("multiple_manifests_lock_versions", &["ws", "ext"][..]),
        ("multiple_manifests_lock_versions", &["ext", "ws"]),
        ("multiple_manifests_lock_versions", &["u", "ws", "ext"]),
        ("multiple_manifests", &["ext", "ws"]),
    ] {
        let render = || {
            let build_info = build_info(dir, order, &["--all-features"]);
            crate2nix::render::CARGO_NIX.render(&build_info).unwrap()
        };
        let first = render();
        for _ in 0..4 {
            assert!(first == render(), "{} {:?}", dir, order);
        }
    }
}
