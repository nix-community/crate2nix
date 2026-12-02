/// Whether `default` is enabled. It enables no other features, but crates
/// like document-features check it.
pub fn default_enabled() -> bool {
    cfg!(feature = "default")
}
