fn main() {
    println!("member_b: shared features: {};", shared::features());
}

#[cfg(test)]
mod tests {
    // Holds with featureUnification = "workspace" only: the dev-dependency
    // of member_a enables "dev" for the test builds of all members. Plain
    // `cargo test -p member_b` fails by design; `cargo test` at the
    // workspace root, or with `resolver.feature-unification = "workspace"`,
    // passes.
    #[test]
    fn unified_features_in_tests() {
        assert_eq!(shared::features(), "a,b,dev");
    }
}
