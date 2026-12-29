// `harness = false`, without libtest's arguments: runs with libtest's way of
// running, whatever `test.engine` is. Its exit code decides.
fn main() {
    let args: Vec<_> = std::env::args().skip(1).collect();
    if std::env::var_os("QUIET").is_none() {
        println!("plain ran, args {args:?}");
    }
    if std::env::var_os("FAIL_PLAIN").is_some() {
        std::process::exit(3);
    }
}
