fn main() {
    println!("member_a: shared features: {};", shared::features());
}

#[cfg(test)]
mod tests {
    #[test]
    fn dev_feature_in_tests() {
        assert!(shared::features().split(',').any(|f| f == "dev"));
    }
}
