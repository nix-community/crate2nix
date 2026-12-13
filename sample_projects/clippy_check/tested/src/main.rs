fn main() {
    println!("{}", tested::answer());
}

#[cfg(test)]
mod tests {
    #[test]
    fn answer() {
        assert_eq!(tested::answer(), 42);
    }
}
