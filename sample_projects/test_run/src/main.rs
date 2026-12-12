fn main() {
    println!("{}", test_run::level("LEVEL"));
}

#[cfg(test)]
mod tests {
    // `test.run.bins."*".env` overrides `test.run."*".env`.
    #[test]
    fn kind_level() {
        assert_eq!(test_run::level("LEVEL"), "bins");
        assert_eq!(test_run::level("GREETING"), "hello");
    }
}
