pub fn verify_target(x: u8) -> u8 {
    assert!(cfg!(kani));
    assert!(shared::compiled_for_kani());
    assert!(macros::verify_host!());
    assert_eq!(env!("BUILT_BY_HOST"), "true");
    x
}
