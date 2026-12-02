fn main() {
    println!(
        "without_defaults: {}, empty_default default: {};",
        no_default::name(),
        empty_default::default_enabled()
    );
}
