use std::path::Path;

// For a member in a subdirectory: its directory, not the workspace's.
#[test]
fn member_compile_time_manifest_dir() {
    let file = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/member.txt");
    assert_eq!(std::fs::read_to_string(file).unwrap(), "member fixture\n");
}

#[test]
fn member_run_time_manifest_dir() {
    let dir = std::env::var("CARGO_MANIFEST_DIR").expect("CARGO_MANIFEST_DIR is set");
    let file = Path::new(&dir).join("tests/fixtures/member.txt");
    assert_eq!(std::fs::read_to_string(file).unwrap(), "member fixture\n");
}
