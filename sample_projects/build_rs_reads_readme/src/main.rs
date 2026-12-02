fn main() {
    println!(
        "{} {}",
        include_str!(concat!(env!("OUT_DIR"), "/readme.txt")),
        default_readme::README
    );
}
