fn main() {
    println!("cargo::metadata=value=from-links");
    println!("cargo::rerun-if-changed=build.rs");
    let dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
    println!("cargo::rustc-env=NATIVE_FILE={dir}/file");
    println!("cargo::rustc-check-cfg=cfg(last_line)");
    // Without a newline.
    print!("cargo::rustc-cfg=last_line");
}
