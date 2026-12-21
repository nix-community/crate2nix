fn main() {
    println!("cargo:rustc-env=FROM_BUILD_HELPER={}", build_helper::VALUE);
}
