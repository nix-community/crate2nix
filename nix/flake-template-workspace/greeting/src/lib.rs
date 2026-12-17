//! The greeting of `hello`.

use colored::Colorize;

/// The text that `hello` prints.
pub fn text() -> &'static str {
    "Hello Nix workspace!"
}

/// The text, coloured.
pub fn colored() -> String {
    text().cyan().to_string()
}

#[cfg(test)]
mod tests {
    #[test]
    fn text_greets_the_workspace() {
        assert!(super::text().contains("workspace"));
    }
}
