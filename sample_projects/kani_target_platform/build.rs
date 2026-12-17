fn main() {
    assert!(!cfg!(kani));
    assert!(!shared::compiled_for_kani());
    println!("cargo:rustc-env=BUILT_BY_HOST=true");
}
