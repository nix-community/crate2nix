/// The variable `name` in the environment.
pub fn env(name: &str) -> Option<String> {
    std::env::var(name).ok()
}

#[cfg(test)]
mod tests {
    // `test.run."*".env` applies to all tests, the `env` of
    // `test.run.integration.api` only to that target, also if the setup
    // hooks see it.
    #[test]
    fn env_of_all_tests() {
        assert_eq!(super::env("RUST_LOG").as_deref(), Some("debug"));
        assert_eq!(super::env("PGDATABASE"), None);
    }

    // Skipped with `test.run.lib."*".flags`.
    #[test]
    fn slow() {
        panic!("skipped with --skip slow");
    }
}
