/// Set by crate2nix-config.nix, with the package set of the target.
const TARGET_ENV: &str = env!("CROSS_CRATE_CONFIG_ENV");
/// From build.rs, which has it from build_helper.
const BUILD_ENV: &str = env!("FROM_BUILD_HELPER");

fn main() {
    println!("{TARGET_ENV} {BUILD_ENV}");
}
