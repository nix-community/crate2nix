fn main() {
    // The readme is a placeholder for `crate2nix generate`, but the build
    // script reads the real one.
    let readme = std::fs::read_to_string("docs/README.md").expect("docs/README.md");
    let first_line = readme.lines().next().unwrap_or_default();
    println!(
        "cargo:rustc-env=MANIFESTS_ONLY_BUILD_SCRIPT={}",
        first_line.trim_start_matches("# ")
    );
}
