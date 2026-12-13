use std::path::Path;
use test_manifest_dir::read_fixture;

// `env!("CARGO_MANIFEST_DIR")`: the crate's directory when the test was
// compiled, which still exists when it runs.
#[test]
fn compile_time_manifest_dir() {
    assert_eq!(
        read_fixture(env!("CARGO_MANIFEST_DIR"), "tests/fixtures/hello.txt"),
        "hello fixture\n"
    );
}

// Like `cargo test`: CARGO_MANIFEST_DIR is set when the test runs, too, to
// the crate's directory, which the test runs in.
#[test]
fn run_time_manifest_dir() {
    let dir = std::env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR is set");
    assert_eq!(
        read_fixture(&dir, "tests/fixtures/hello.txt"),
        "hello fixture\n"
    );
    assert_eq!(
        Path::new(&dir).canonicalize().unwrap(),
        std::env::current_dir().unwrap().canonicalize().unwrap()
    );
}
