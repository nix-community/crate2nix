/// Which source this crate was built from. ../../../test.nix replaces
/// "original" in its alternative source.
pub fn source() -> &'static str {
    "original"
}

/// How the greeting is said, depending on the features.
pub fn manner() -> &'static str {
    if cfg!(feature = "shout") {
        "shouting"
    } else {
        "quietly"
    }
}
