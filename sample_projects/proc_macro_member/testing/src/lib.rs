/// What the macro expands to.
pub fn expanded() -> &'static str {
    macros::greeted!()
}

/// The content of a string literal.
pub fn unquoted(literal: &str) -> &str {
    literal.trim_matches('"')
}
