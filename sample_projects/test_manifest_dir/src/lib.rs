use std::path::Path;

/// Reads the file `path` relative to the directory `dir`.
pub fn read_fixture(dir: impl AsRef<Path>, path: &str) -> String {
    let file = dir.as_ref().join(path);
    std::fs::read_to_string(&file).unwrap_or_else(|e| panic!("reading {}: {}", file.display(), e))
}

#[cfg(test)]
mod tests {
    // A unit test finds its fixture with the directory of the crate when it
    // was compiled, as with cargo.
    #[test]
    fn unit_compile_time_manifest_dir() {
        assert_eq!(
            super::read_fixture(env!("CARGO_MANIFEST_DIR"), "tests/fixtures/hello.txt"),
            "hello fixture\n"
        );
    }
}
