// `tests/fixtures` is only in the source of the tests (`test.build.src`).
#[test]
fn fixture() {
    assert_eq!(
        include_str!("fixtures/schema.sql"),
        std::fs::read_to_string("tests/fixtures/schema.sql").unwrap()
    );
}
