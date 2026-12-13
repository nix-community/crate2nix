use std::path::{Path, PathBuf};

// Where insta puts the snapshots of this file: `snapshots/` next to it, from
// the workspace root (`INSTA_WORKSPACE_ROOT`) and `file!()`.
fn snapshot_file(name: &str) -> PathBuf {
    let root = std::env::var("INSTA_WORKSPACE_ROOT").expect("INSTA_WORKSPACE_ROOT is set");
    Path::new(&root)
        .join(Path::new(file!()).parent().unwrap())
        .join("snapshots")
        .join(format!("snapshot__{name}.snap"))
}

// Like insta's `assert_snapshot!`: compares with the snapshot and, with
// `SNAPSHOT_UPDATE=1`, writes a new one, `<name>.snap.new`.
#[test]
fn greeting() {
    let value = snapshots::greeting("crate2nix");
    let file = snapshot_file("greeting");
    if std::env::var("SNAPSHOT_UPDATE").as_deref() == Ok("1") {
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        std::fs::write(file.with_extension("snap.new"), &value).unwrap();
    } else {
        assert_eq!(std::fs::read_to_string(&file).unwrap(), value);
    }
}

// The runner runs the tests in the crate's directory in the checkout.
#[test]
fn runs_in_the_checkout() {
    let dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
    assert_eq!(
        Path::new(&dir).canonicalize().unwrap(),
        std::env::current_dir().unwrap().canonicalize().unwrap()
    );
    assert!(Path::new(&dir).join("Cargo.toml").exists());
}
