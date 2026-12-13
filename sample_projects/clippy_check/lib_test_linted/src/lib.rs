/// The answer: clean for `cargo clippy`, but not for `cargo clippy --tests`.
pub fn answer() -> u32 {
    42
}

#[cfg(test)]
mod tests {
    // A `return` that clippy finds needless, only in the unit tests.
    fn expected() -> u32 {
        return 42;
    }

    #[test]
    fn answer() {
        assert_eq!(super::answer(), expected());
    }
}
