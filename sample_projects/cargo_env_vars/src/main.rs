//! Checks the environment variables that cargo sets when compiling crates.

/// The `description` from Cargo.toml, forwarded with `crateMetadata` (#356).
const DESCRIPTION: &str = env!("CARGO_PKG_DESCRIPTION");
/// The bin target is named like the package, so this is the same as for the lib.
const BIN_CRATE_NAME: &str = env!("CARGO_CRATE_NAME");
/// The path of the cargo binary (#409).
const CARGO: &str = env!("CARGO");
const BUILD_RS_CARGO_VERSION: &str =
    include_str!(concat!(env!("OUT_DIR"), "/cargo_version.txt"));
const MACRO_CARGO_VERSION: &str = cargo_path_macro::cargo_version!();

fn main() {
    assert_eq!(cargo_env_vars::LIB_CRATE_NAME, "cargo_env_vars");
    assert_eq!(BIN_CRATE_NAME, "cargo_env_vars");
    assert_eq!(
        DESCRIPTION,
        "Checks the \"env vars\" that `cargo` sets, like $CARGO"
    );
    assert!(
        std::path::Path::new(CARGO).is_absolute(),
        "CARGO is not an absolute path: {CARGO:?}"
    );
    assert!(BUILD_RS_CARGO_VERSION.starts_with("cargo "));
    assert_eq!(MACRO_CARGO_VERSION, BUILD_RS_CARGO_VERSION);
    println!("lib crate name: {}", cargo_env_vars::LIB_CRATE_NAME);
    println!("bin crate name: {BIN_CRATE_NAME}");
    println!(
        "build script crate name: {}",
        cargo_env_vars::BUILD_RS_CRATE_NAME
    );
    println!("description: {DESCRIPTION}");
    println!("cargo version: {BUILD_RS_CARGO_VERSION}");
    println!("all cargo env vars are set");
}
