// cargo sets CARGO for build scripts, too.
use std::{env, fs, path::Path, process::Command};

fn main() {
    let cargo = env::var("CARGO").expect("CARGO is not set for the build script");
    let output = Command::new(&cargo)
        .arg("--version")
        .output()
        .unwrap_or_else(|e| panic!("cannot run {cargo:?}: {e}"));
    assert!(output.status.success(), "{cargo:?} --version failed");
    let version = String::from_utf8(output.stdout).unwrap();
    let out = Path::new(&env::var("OUT_DIR").unwrap()).join("cargo_version.txt");
    fs::write(out, version.trim()).unwrap();
}
