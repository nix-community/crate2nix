fn main() {
    println!("Hello, {}!", macros::greeted!());
    println!("helper for the target: macro support {}", helper::macro_support());
}
