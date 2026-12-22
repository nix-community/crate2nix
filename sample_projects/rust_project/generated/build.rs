fn main() {
    let out = std::env::var("OUT_DIR").unwrap();
    std::fs::write(format!("{out}/generated.rs"), build_helper::code()).unwrap();
    let native = std::env::var("DEP_NATIVE_VALUE").unwrap();
    println!("cargo::rustc-check-cfg=cfg(has_magic)");
    println!("cargo::rustc-check-cfg=cfg(kind, values(\"something\"))");
    println!("cargo::rustc-cfg=has_magic");
    println!("cargo::rustc-cfg=kind=\"something\"");
    println!("cargo::rustc-env=GENERATED_STAMP=a=b, \"quoted\"");
    println!("cargo::rustc-env=GENERATED_FILE={out}/generated.rs");
    println!("cargo::rustc-env=GENERATED_NATIVE={native}");
    println!("cargo::rerun-if-changed=build.rs");
}
