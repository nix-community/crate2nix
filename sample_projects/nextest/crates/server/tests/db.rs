use std::process::Command;

fn psql(sql: &str) -> String {
    let output = Command::new("psql")
        .args(["-v", "ON_ERROR_STOP=1", "-tAc", sql])
        .output()
        .unwrap();
    assert!(output.status.success(), "{output:?}");
    String::from_utf8(output.stdout).unwrap().trim().to_owned()
}

#[test]
fn connects() {
    assert_eq!(psql("select current_database()"), "nextest_server");
}

// Each test runs in a process of its own, against the same server.
#[test]
fn writes() {
    psql("create table t (id int)");
    psql("insert into t values (1)");
    assert_eq!(psql("select count(*) from t"), "1");
}
