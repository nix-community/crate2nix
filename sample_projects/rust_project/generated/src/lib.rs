include!(env!("GENERATED_FILE"));

pub mod again {
    include!(concat!(env!("OUT_DIR"), "/generated.rs"));
}

pub const STAMP: &str = env!("GENERATED_STAMP");
pub const NATIVE: &str = env!("GENERATED_NATIVE");

#[cfg(all(has_magic, kind = "something"))]
pub fn magic() -> u32 {
    let _thing = util::Thing;
    again::NUMBER
}
