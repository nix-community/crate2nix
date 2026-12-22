fn main() {
    println!("cargo::metadata=value=from-links");
    println!("cargo::rerun-if-changed=build.rs");
}
