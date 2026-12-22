//! A binary that isn't named like the package: cargo and crate2nix's
//! `buildRustCrate` set `CARGO_CRATE_NAME` to its name, `extra_tool`, nixpkgs'
//! to the library's (#158).

fn main() {
    println!("extra bin crate name: {}", env!("CARGO_CRATE_NAME"));
}

#[test]
fn extra_bin_crate_name() {
    assert_eq!(env!("CARGO_CRATE_NAME"), "extra_tool");
}
