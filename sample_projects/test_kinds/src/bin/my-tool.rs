fn main() {
    println!("{} (my-tool)", test_kinds::greeting());
}

#[cfg(test)]
mod tests {
    #[test]
    fn my_tool_unit_test() {
        test_kinds::assert_kind_allowed("bin");
    }
}
