// With the dev-dependency `allowed`, which only the tests have.
#[test]
fn answer() {
    assert_eq!(tested::answer(), allowed::answer());
}
