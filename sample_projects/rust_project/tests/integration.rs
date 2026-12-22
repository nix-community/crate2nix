use pretty_assertions::assert_eq;

#[test]
fn integration() {
    let value: u32 = util::extra(1);
    assert_eq!(value, 2);
    assert_eq!(testing::five(), 5);
    let status = std::process::Command::new(env!("CARGO_BIN_EXE_rust_project")).status();
    assert!(status.unwrap().success());
}
