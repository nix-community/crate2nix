// `flags = [ "--test-threads=1" ]`: one test at a time, also in processes of
// their own.
use std::{fs::File, thread::sleep, time::Duration};

fn alone() {
    File::create_new("lock").expect("another test runs at the same time");
    sleep(Duration::from_millis(100));
    std::fs::remove_file("lock").unwrap();
}

#[test]
fn a() {
    alone();
}

#[test]
fn b() {
    alone();
}

#[test]
fn c() {
    alone();
}
