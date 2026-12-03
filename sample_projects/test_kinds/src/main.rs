fn main() {
    println!("{}", test_kinds::greeting());
}

#[cfg(test)]
mod tests {
    #[test]
    fn bin_unit_test() {
        test_kinds::assert_kind_allowed("bin");
    }
}
