use std::process::Command;

// The executable of the crate, next to the tests.
#[test]
fn runs_the_binary() {
    let output = Command::new(env!("CARGO_BIN_EXE_nextest-server"))
        .output()
        .unwrap();
    assert_eq!(output.stdout, b"1 + 2 = 3\n");
}

// nextest also has the path in a variable at run time.
#[test]
fn nextest_knows_the_binary() {
    let exe = std::env::var("NEXTEST_BIN_EXE_nextest-server").unwrap();
    assert!(Command::new(exe).status().unwrap().success());
}
