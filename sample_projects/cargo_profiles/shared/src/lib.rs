/// Describes how this crate was compiled.
pub fn describe() -> String {
    format!(
        "debug_assertions={} panic={}",
        cfg!(debug_assertions),
        if cfg!(panic = "abort") { "abort" } else { "unwind" }
    )
}
