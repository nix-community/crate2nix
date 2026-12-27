// `harness = false`, with the arguments that cargo-nextest uses, like
// libtest-mimic: `engine = "nextest"` for this target works.
fn main() {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let has = |arg: &str| args.iter().any(|a| a == arg);
    if has("--list") {
        // With a filter that matches no test.
        if !has("--ignored") && !has("none") {
            println!("first: test\nsecond: test");
        }
        return;
    }
    println!("protocol ran, args {args:?}");
}
