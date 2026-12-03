fn main() {
    println!(
        "Hello from {}, {} and {}!",
        manifests_only::source(),
        greeter::source(),
        env!("MANIFESTS_ONLY_BUILD_SCRIPT")
    );
}
