#[test]
fn links_the_library_of_the_dev_dependency() {
    assert!(dev_dep::version_number() > 0);
}
