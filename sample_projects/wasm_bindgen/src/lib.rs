use wasm_bindgen::prelude::*;

/// Exported to JavaScript by wasm-bindgen.
#[wasm_bindgen]
pub fn greet(name: &str) -> String {
    format!("Hello, {name}, from Rust compiled to wasm!")
}
