// What the documentation tests use from the build script: a file in OUT_DIR
// (with a documentation test of its own), a `--cfg` and an environment
// variable.
fn main() {
    let out_dir = std::env::var("OUT_DIR").unwrap();
    std::fs::write(
        format!("{out_dir}/generated.rs"),
        "/// ```\n/// assert_eq!(doctests::generated(), 42);\n/// ```\npub fn generated() -> i32 { 42 }\n",
    )
    .unwrap();
    println!("cargo:rustc-cfg=has_generated");
    println!("cargo:rustc-env=DOCTESTS_ENV=from build.rs");
}
