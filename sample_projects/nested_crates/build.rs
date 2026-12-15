// Like a build script that registers the plugins or examples it finds on
// disk: it counts the directories beside it with a `Cargo.toml`. `inner` is
// one, but it is a crate of the workspace nested in this one, so crate2nix
// leaves it out of the source (unless `skipNestedCrates = false`) and the
// count is 0, where `cargo build` gives 1.
fn main() {
    let crates = std::fs::read_dir(".")
        .map(|dir| {
            dir.filter_map(Result::ok)
                .filter(|entry| entry.path().join("Cargo.toml").exists())
                .count()
        })
        .unwrap_or(0);
    println!("cargo:rustc-env=CRATES_BESIDE={crates}");
}
