fn main() {
    println!("{} (other)", test_kinds::greeting());
}

#[cfg(test)]
mod tests {
    #[test]
    fn other_bin_unit_test() {
        test_kinds::assert_kind_allowed("bin");
    }
}
