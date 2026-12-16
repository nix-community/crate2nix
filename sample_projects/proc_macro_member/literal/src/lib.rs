/// `content` as a string literal.
#[cfg(feature = "std")]
pub fn quoted(content: &str) -> String {
    format!("{content:?}")
}
