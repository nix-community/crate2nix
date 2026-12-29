//! The library, with unit tests.

/// Adds two numbers.
pub fn add(a: i32, b: i32) -> i32 {
    a + b
}

#[cfg(test)]
mod tests {
    #[test]
    fn adds() {
        assert_eq!(super::add(1, 2), 3);
    }

    #[test]
    fn runs_in_the_source() {
        let dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
        assert!(std::path::Path::new(&dir).join("tests/api.rs").exists());
        assert!(std::path::Path::new("tests/api.rs").exists());
    }
}
