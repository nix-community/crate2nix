#[kani::proof]
fn host_and_target_separation() {
    let x: u8 = kani::any();
    assert_eq!(kani_target_platform::verify_target(x), x);
}
