/// `CARGO_CRATE_NAME` when compiling the library: the package name with `-`
/// replaced by `_` (#158).
pub const LIB_CRATE_NAME: &str = env!("CARGO_CRATE_NAME");
