// Like rusqlite_migration (#440): a build script that reads the package's
// readme through CARGO_PKG_README.
use std::{env, fs, path::Path};

fn main() {
    let readme = env::var("CARGO_PKG_README").expect("CARGO_PKG_README is not set");
    assert!(!readme.is_empty(), "CARGO_PKG_README is empty");
    let manifest_dir = env::var("CARGO_MANIFEST_DIR").unwrap();
    let text = fs::read_to_string(Path::new(&manifest_dir).join(&readme))
        .unwrap_or_else(|e| panic!("cannot read readme {readme:?}: {e}"));
    let out = Path::new(&env::var("OUT_DIR").unwrap()).join("readme.txt");
    // The readme is a one-line Markdown heading.
    fs::write(out, text.trim().trim_start_matches("# ")).unwrap();
}
