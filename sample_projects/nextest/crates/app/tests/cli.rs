use std::process::Command;

fn var(name: &str) -> String {
    std::env::var(name).unwrap_or_else(|e| panic!("{name}: {e}"))
}

#[test]
fn binaries() {
    for path in [
        env!("CARGO_BIN_EXE_my-tool").to_string(),
        var("NEXTEST_BIN_EXE_my-tool"),
        var("NEXTEST_BIN_EXE_my_tool"),
    ] {
        let output = Command::new(&path).output().unwrap();
        assert_eq!(output.stdout, b"my-tool\n", "{path}");
    }
}

// Not the script that sets the `env`.
#[test]
fn current_exe() {
    let exe = std::env::current_exe().unwrap();
    assert_eq!(exe.parent().unwrap(), std::env::current_dir().unwrap().join("target/debug"));
    assert_eq!(std::env::args().next().unwrap(), exe.to_str().unwrap());
}

#[test]
fn environment() {
    let dir = std::env::current_dir().unwrap();
    assert_eq!(var("CARGO_MANIFEST_DIR"), dir.to_str().unwrap());
    assert_eq!(var("INSTA_WORKSPACE_ROOT"), dir.to_str().unwrap());
    assert_eq!(var("INSTA_UPDATE"), "no");
    assert_eq!(var("CARGO_PKG_NAME"), "my-app");
    assert_eq!(var("CARGO_PKG_VERSION"), "1.2.3");
    assert_eq!(var("NEXTEST_BINARY_ID"), "my-app::cli");
    assert_eq!(var("LEVEL"), "cli");
    assert_eq!(var("ONLY_CLI"), "a 'b' \"c\" $HOME\nline 2 ");
}
