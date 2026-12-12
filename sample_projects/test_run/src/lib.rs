/// Runs with `test.run.doc."*".env.DOC_VAR`:
///
/// ```
/// assert_eq!(std::env::var("DOC_VAR").unwrap(), "doc");
/// ```
pub fn level(name: &str) -> String {
    std::env::var(name).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::level;

    // `test.run."*".env`
    #[test]
    fn greeting() {
        assert_eq!(level("GREETING"), "hello");
        assert_eq!(level("LEVEL"), "all");
    }

    // Skipped with `test.run.lib."*".flags`.
    #[test]
    fn slow() {
        panic!("skipped with --skip slow");
    }
}
