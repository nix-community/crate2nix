/// `CARGO_CRATE_NAME` when compiling the library: the package name with `-`
/// replaced by `_` (#158).
pub const LIB_CRATE_NAME: &str = env!("CARGO_CRATE_NAME");
/// The same when compiling the build script: `build_script_build` with cargo
/// and crate2nix's `buildRustCrate`, not with nixpkgs'.
pub const BUILD_RS_CRATE_NAME: &str = env!("BUILD_RS_CRATE_NAME");
