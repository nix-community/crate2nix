/// From a file that a macro finds with CARGO_MANIFEST_DIR.
pub const TEXT: &str = macros::include_text!("text.txt");

pub fn five() -> u32 {
    let _thing = util::Thing;
    TEXT.trim().len() as u32
}
