fn main() {
    println!("cargo:rustc-env=GENERATED={}", codegen::generated());
}
