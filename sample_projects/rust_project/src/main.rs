// Where "go to definition" leads for these is part of the check
// `rust_project` in tests.nix.
// definition: extra(hello)
// definition: NUMBER
// definition: to_string
// definition: println!

use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize, macros::Hello)]
struct Point {
    x: u32,
}

fn main() {
    let hello: u32 = Point::hello();
    let sum: u32 = util::extra(hello) + generated::magic() + generated::NUMBER;
    let native: &str = generated::NATIVE;
    let point = Point { x: sum };
    let text: String = json::to_string(&point).unwrap();
    println!("{text} {native} {}", generated::STAMP);
    println!("{}", env!("PROJECT_GREETING"));
}

#[cfg(test)]
mod tests {
    use pretty_assertions::assert_eq;

    #[test]
    fn unit() {
        let hello: u32 = super::Point::hello();
        assert_eq!(hello, testing::five());
    }
}
