/// The enabled features of this crate, joined by ",".
pub fn features() -> String {
    let mut features = Vec::new();
    if cfg!(feature = "a") {
        features.push("a");
    }
    if cfg!(feature = "b") {
        features.push("b");
    }
    if cfg!(feature = "dev") {
        features.push("dev");
    }
    features.join(",")
}
