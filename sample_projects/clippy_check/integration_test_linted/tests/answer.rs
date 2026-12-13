// A `return` that clippy finds needless, only in the integration test.
fn expected() -> u32 {
    return 42;
}

#[test]
fn answer() {
    assert_eq!(integration_test_linted::answer(), expected());
}
