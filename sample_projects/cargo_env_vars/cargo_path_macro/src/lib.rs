//! Like the macros of sqlx and proc-macro-crate (#409): reads `CARGO` from
//! the environment of the rustc process that expands the macro and runs it.
use proc_macro::TokenStream;
use std::process::Command;

/// Expands to the output of `$CARGO --version` as a string literal.
#[proc_macro]
pub fn cargo_version(_input: TokenStream) -> TokenStream {
    let cargo = std::env::var("CARGO").expect("CARGO is not set for the proc-macro");
    let output = Command::new(&cargo)
        .arg("--version")
        .output()
        .unwrap_or_else(|e| panic!("cannot run {cargo:?}: {e}"));
    assert!(output.status.success(), "{cargo:?} --version failed");
    let version = String::from_utf8(output.stdout).unwrap();
    format!("{:?}", version.trim()).parse().unwrap()
}
