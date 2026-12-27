use proc_macro::TokenStream;

/// Expands to 42.
#[proc_macro]
pub fn answer(_: TokenStream) -> TokenStream {
    "42".parse().unwrap()
}

#[cfg(test)]
mod tests {
    #[test]
    fn in_a_proc_macro_crate() {}
}
