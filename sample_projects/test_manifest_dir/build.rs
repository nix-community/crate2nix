use std::path::Path;

// The build script runs in the crate's directory with CARGO_MANIFEST_DIR set
// to it, as with cargo: with crate2nix, the build directory, also in test
// builds, whose tests get the crate's directory in the store instead.
fn main() {
    let dir = std::env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR is set");
    assert_eq!(
        Path::new(&dir).canonicalize().unwrap(),
        std::env::current_dir().unwrap().canonicalize().unwrap(),
        "the build script runs in CARGO_MANIFEST_DIR"
    );
    assert!(
        !dir.starts_with("/nix/store/"),
        "the build script got a CARGO_MANIFEST_DIR in the store: {dir}"
    );
    assert!(Path::new(&dir).join("tests/fixtures/hello.txt").is_file());
}
