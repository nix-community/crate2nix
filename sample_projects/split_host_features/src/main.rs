fn main() {
    // The proc-macro gets `host-only`, as the build script does.
    assert!(macros::host_only!());
    if shared::host_only() {
        println!("host-only leaked into the target build");
    } else {
        println!("target build without host-only");
    }
}
