mod words;

/// Where this crate is, to show that it was built from the real source.
pub fn source() -> &'static str {
    words::SOURCE
}
