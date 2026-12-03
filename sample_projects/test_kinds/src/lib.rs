//! A crate with tests of every kind: unit tests of the library and of two
//! binaries, and two integration tests. Each test fails unless its kind is
//! listed in the environment variable `TEST_KINDS_ALLOWED`, so that a test
//! run shows which kinds of tests ran.

/// The greeting that the binaries print.
pub fn greeting() -> &'static str {
    "Hello, test_kinds!"
}

/// Panics unless `kind` ("lib", "bin" or "test") is one of the
/// space-separated kinds in `TEST_KINDS_ALLOWED`.
pub fn assert_kind_allowed(kind: &str) {
    let allowed = std::env::var("TEST_KINDS_ALLOWED").unwrap_or_default();
    assert!(
        allowed.split_whitespace().any(|k| k == kind),
        "the {kind} tests must not run, TEST_KINDS_ALLOWED={allowed:?}"
    );
}

#[cfg(test)]
mod tests {
    #[test]
    fn lib_unit_test() {
        super::assert_kind_allowed("lib");
    }
}
