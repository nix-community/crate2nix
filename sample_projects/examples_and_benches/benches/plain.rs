// A benchmark with `harness = false`, like one of criterion: a plain
// executable. Without arguments, as the `benches` check runs it, it runs
// each benchmark once without measuring.
fn main() {
    let measure = std::env::args().any(|arg| arg == "--bench");
    let label = std::env::var("BENCH_LABEL").unwrap_or_else(|_| "unset".to_string());
    println!(
        "plain bench: answer {} measure {} label {}",
        examples_and_benches::answer(),
        measure,
        label
    );
}
