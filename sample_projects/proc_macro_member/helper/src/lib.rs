/// Whether the feature for proc-macros is enabled.
pub fn macro_support() -> bool {
    cfg!(feature = "macro-support")
}
