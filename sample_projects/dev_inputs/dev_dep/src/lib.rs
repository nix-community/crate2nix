extern "C" {
    fn LZ4_versionNumber() -> i32;
}

/// The version of the linked lz4.
pub fn version_number() -> i32 {
    // SAFETY: takes no arguments and has no preconditions.
    unsafe { LZ4_versionNumber() }
}
