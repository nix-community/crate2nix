fn main() {
    println!("1 + 2 = {}", nextest_server::add(1, 2));
}

#[cfg(test)]
mod tests {
    #[test]
    fn in_the_binary() {}
}
