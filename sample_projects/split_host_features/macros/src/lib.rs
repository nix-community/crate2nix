use proc_macro::TokenStream;

/// Expands to whether `shared` was built with `host-only` for this proc-macro.
#[proc_macro]
pub fn host_only(_input: TokenStream) -> TokenStream {
    shared::host_only().to_string().parse().unwrap()
}
