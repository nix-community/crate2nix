/// The greeting.
pub fn greeting() -> &'static str {
    "Hello, cargo_lints!"
}

// Unused: `dead_code = "allow"` in Cargo.toml.
fn unused() {}
