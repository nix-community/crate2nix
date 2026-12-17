use proc_macro::TokenStream;

#[proc_macro]
pub fn verify_host(_input: TokenStream) -> TokenStream {
    assert!(!cfg!(kani));
    assert!(!shared::compiled_for_kani());
    "true".parse().unwrap()
}
