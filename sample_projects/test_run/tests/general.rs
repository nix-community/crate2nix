// `test.run.integration."*"`.
#[test]
fn kind_level() {
    assert_eq!(test_run::level("LEVEL"), "integration");
}
