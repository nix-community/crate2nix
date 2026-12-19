// A benchmark with the default harness (libtest). Without `--bench`, as
// `cargo test --bench '*'` runs it, its tests run once.
#[test]
fn bench_answer() {
    assert_eq!(examples_and_benches::answer(), 42);
    assert_eq!(dev_helper::greeting(), "hello from dev_helper");
}
