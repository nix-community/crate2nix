use proc_macro::TokenStream;

fn greeted_source() -> String {
    assert!(helper::macro_support());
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
            "proc-macro member"
        );
    }
}
