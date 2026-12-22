// Like the build scripts of `-sys` crates with the `pkg-config` crate.
use std::process::Command;

fn main() {
    let library = "liblz4";
    let output = Command::new("pkg-config")
        .args(["--libs", library])
        .output()
        .expect("pkg-config not found");
    assert!(output.status.success(), "pkg-config doesn't find {library}");
    for flag in String::from_utf8(output.stdout).unwrap().split_whitespace() {
        if let Some(path) = flag.strip_prefix("-L") {
            println!("cargo:rustc-link-search=native={path}");
        } else if let Some(name) = flag.strip_prefix("-l") {
            println!("cargo:rustc-link-lib={name}");
        }
    }
}
