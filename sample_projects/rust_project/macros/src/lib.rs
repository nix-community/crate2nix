use proc_macro::{TokenStream, TokenTree};

/// `fn hello() -> u32` for a struct.
#[proc_macro_derive(Hello)]
pub fn hello(input: TokenStream) -> TokenStream {
    let mut tokens = input.into_iter().skip_while(|t| t.to_string() != "struct");
    let name = tokens.nth(1).unwrap();
    format!("impl {name} {{ fn hello() -> u32 {{ 5 }} }}")
        .parse()
        .unwrap()
}

/// The text of a file, relative to the crate that uses the macro.
#[proc_macro]
pub fn include_text(input: TokenStream) -> TokenStream {
    let Some(TokenTree::Literal(file)) = input.into_iter().next() else {
        panic!("expected a file name");
    };
    let directory = std::env::var("CARGO_MANIFEST_DIR").unwrap();
    let path = std::path::Path::new(&directory).join(file.to_string().trim_matches('"'));
    let text = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{path:?}: {e}"));
    format!("{text:?}").parse().unwrap()
}
