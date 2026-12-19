//! A proc-macro dependency of `api_docs_lib`.

use proc_macro::TokenStream;

/// Returns the item unchanged.
#[proc_macro_attribute]
pub fn documented(_attr: TokenStream, item: TokenStream) -> TokenStream {
    item
}
