/// Describes how this crate was compiled.
pub fn describe() -> String {
    format!(
        "debug_assertions={} panic={} rustflags={}",
        cfg!(debug_assertions),
        if cfg!(panic = "abort") { "abort" } else { "unwind" },
        cfg!(profile_rustflags)
    )
}
