// Needs a running PostgreSQL server with the database `$PGDATABASE`.
use std::process::Command;

// With `psql` instead of a crate, to have no dependencies. Like any client, it
// connects to `$PGHOST`, `$PGDATABASE` as `$PGUSER`.
fn query(sql: &str) -> String {
    let output = Command::new("psql")
        .args(["-v", "ON_ERROR_STOP=1", "-tAc", sql])
        .output()
        .unwrap();
    assert!(output.status.success(), "{output:?}");
    String::from_utf8(output.stdout).unwrap().trim().to_string()
}

#[test]
fn database() {
    assert_eq!(my_server::env("PGDATABASE").as_deref(), Some("api_test"));
    assert_eq!(query("SELECT current_database()"), "api_test");
}

// `preRun` runs after the setup hook started the server.
#[test]
fn schema_of_pre_run() {
    assert_eq!(query("SELECT name FROM users"), "alice");
}

#[test]
fn env_of_all_tests() {
    assert_eq!(my_server::env("RUST_LOG").as_deref(), Some("debug"));
}
