//! `CARGO_CRATE_NAME` per target, as cargo and crate2nix's `buildRustCrate` set
//! it. Fails with nixpkgs', which can't (#158).

#[test]
fn crate_names() {
    assert_eq!(env!("CARGO_CRATE_NAME"), "crate_names");
    assert_eq!(cargo_env_vars::LIB_CRATE_NAME, "cargo_env_vars");
    assert_eq!(cargo_env_vars::BUILD_RS_CRATE_NAME, "build_script_build");
}
