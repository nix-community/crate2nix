// Its exit code decides, and its arguments are those of `cargo test -- <args>`.
fn main() {
    let args: Vec<_> = std::env::args().skip(1).collect();
    println!(
        "custom-main: answer {}, cfg(test) {}, args {args:?}",
        tests_without_harness::answer(),
        cfg!(test)
    );
    if std::env::var_os("FAIL").is_some() {
        std::process::exit(3);
    }
}
