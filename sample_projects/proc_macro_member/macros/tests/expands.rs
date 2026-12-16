#[test]
fn expands_in_an_integration_test() {
    assert_eq!(macros::greeted!(), "proc-macro member");
}
