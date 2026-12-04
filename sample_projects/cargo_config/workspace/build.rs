#![allow(unexpected_cfgs)]

// The rustflags apply to the build script, too (without cross-compilation),
// and the [env] variables are set when it runs.
fn main() {
    println!(
        "cargo:rustc-env=BUILD_RS=inner_unix:{},plain:{}",
        cfg!(inner_unix),
        std::env::var("PLAIN_VAR").unwrap_or_else(|_| "unset".to_string())
    );
}
