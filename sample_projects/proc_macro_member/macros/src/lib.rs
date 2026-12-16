use proc_macro::TokenStream;

fn greeted_source() -> String {
    assert!(helper::macro_support());
    // Only with the features that different members enable: the direct build
    // of this crate (`std`) and `custom` (`literal`).
    #[cfg(all(feature = "std", feature = "literal"))]
    return literal::quoted("proc-macro member");
    #[cfg(not(all(feature = "std", feature = "literal")))]
    format!("{:?}", "proc-macro member")
}

/// Expands to a string literal.
#[proc_macro]
pub fn greeted(_input: TokenStream) -> TokenStream {
    greeted_source().parse().unwrap()
}

#[cfg(test)]
mod tests {
    #[test]
    fn expands_to_a_literal() {
        assert_eq!(
            testing::unquoted(&super::greeted_source()),
            testing::expanded()
        );
    }
}
