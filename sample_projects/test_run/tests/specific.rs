// `test.run.integration.specific` overrides `test.run.integration."*"`,
// and its `inputs` are on the PATH.
#[test]
fn target_level() {
    assert_eq!(test_run::level("LEVEL"), "specific");
    let status = std::process::Command::new("hello").status().unwrap();
    assert!(status.success());
}
