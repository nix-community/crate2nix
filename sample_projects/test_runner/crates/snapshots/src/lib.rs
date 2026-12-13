/// The value that the snapshot test checks.
pub fn greeting(name: &str) -> String {
    format!("Hello, {name}!\n")
}

// The unit tests run before the integration tests, in another executable.
#[cfg(test)]
mod tests {
    // crate2nixConfig's `test.run."*".env` reaches the tests, see tests.nix
    // ("test_runner"), which sets EXPECT_FROM_CONFIG.
    #[test]
    fn config_env() {
        if let Ok(expected) = std::env::var("EXPECT_FROM_CONFIG") {
            assert_eq!(std::env::var("FROM_CONFIG").ok(), Some(expected));
        }
    }

    // Fails if FAIL is set: the runner still runs the integration tests.
    #[test]
    fn fails_on_request() {
        assert!(std::env::var("FAIL").is_err(), "FAIL is set");
    }
}
