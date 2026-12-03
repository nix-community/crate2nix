// The `extra` feature is only enabled by the workspace-hack crate.
#[cfg(feature = "extra")]
pub fn extra() -> &'static str {
    "extra enabled"
}
