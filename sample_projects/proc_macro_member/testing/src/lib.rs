/// The content of a string literal.
pub fn unquoted(literal: &str) -> &str {
    literal.trim_matches('"')
}
