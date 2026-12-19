/// A plugin, built as a dynamic library (`crate-type = ["cdylib"]`).
#[no_mangle]
pub extern "C" fn plugin_answer() -> u32 {
    examples_and_benches::answer()
}
