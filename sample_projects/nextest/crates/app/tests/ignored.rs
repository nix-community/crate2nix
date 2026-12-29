#[test]
#[ignore = "runs with --ignored or --include-ignored in `flags`"]
fn ignored() {
    println!("the ignored test ran");
}

#[test]
fn not_ignored() {
    println!("the other test ran");
}
