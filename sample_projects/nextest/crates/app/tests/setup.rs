// `preRun` and `postRun`.
#[test]
fn sees_pre_run() {
    assert_eq!(std::env::var("FROM_PRE_RUN").as_deref(), Ok("yes"));
    assert_eq!(std::env::var("LEVEL").as_deref(), Ok("pre-run"));
    assert_eq!(std::fs::read_to_string("pre-run").unwrap(), "1\n");
}

#[test]
fn also_sees_pre_run() {
    sees_pre_run();
}
