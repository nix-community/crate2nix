//! A library with documentation tests, run with `runTests = [ "doc" ]`.
//!
//! ```
//! assert_eq!(doctests::answer(), 42);
//! assert_eq!(doctests::generated(), 42);
//! assert_eq!(env!("DOCTESTS_ENV"), "from build.rs");
//! assert!(cfg!(feature = "foo"));
//! ```

include!(concat!(env!("OUT_DIR"), "/generated.rs"));

/// Uses the `--cfg` of the build script and the dev-dependency.
///
/// ```
/// assert_eq!(doctests::answer(), dev_dep::forty_two());
/// ```
#[cfg(has_generated)]
pub fn answer() -> i32 {
    42
}

/// Fails if `DOCTESTS_FAIL` is set when the tests run.
///
/// ```
/// assert!(std::env::var_os("DOCTESTS_FAIL").is_none(), "DOCTESTS_FAIL is set");
/// ```
pub fn fails_on_request() {}

/// Only compiled.
///
/// ```no_run
/// loop {}
/// ```
pub fn no_run() {}

/// Must not compile.
///
/// ```compile_fail
/// let x: i32 = "not a number";
/// ```
pub fn compile_fail() {}

/// Not run.
///
/// ```ignore
/// panic!("ignored");
/// ```
pub fn ignored() {}

/// Skipped with `testCrateFlags = [ "--skip" "skipped" ]`.
///
/// ```
/// panic!("skipped with --skip");
/// ```
pub fn skipped() {}

/// Gets the `[env]` variables of `.cargo/config.toml`, like with cargo.
///
/// ```
/// assert_eq!(
///     option_env!("DOCTESTS_CONFIG_ENV"),
///     std::env::var("DOCTESTS_EXPECTED_CONFIG_ENV").ok().as_deref(),
/// );
/// ```
pub fn cargo_config_env() {}

#[cfg(test)]
mod tests {
    #[test]
    fn lib_unit_test() {
        assert_eq!(super::answer(), 42);
    }
}
