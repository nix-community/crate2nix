fn main() {
    println!(
        "zlib {}, {}, {}",
        native_dep::version(),
        env!("GENERATED"),
        env!("APP_GREETING")
    );
}
