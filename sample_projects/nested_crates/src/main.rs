// Like a build script that uses a template, this reads a file in a
// subdirectory with a `Cargo.toml` that is not a crate of the workspace.
const TEMPLATE: &str = include_str!("../fixtures/template/Cargo.toml");

fn main() {
    let template = TEMPLATE.lines().next().unwrap_or_default();
    println!("Hello from {} and {}!", inner::name(), template);
    println!("Crates beside: {}", env!("CRATES_BESIDE"));
}
