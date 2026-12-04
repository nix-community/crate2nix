fn main() {
    println!(
        "main: debug_assertions={} panic={}; shared: {}; build script: {}",
        cfg!(debug_assertions),
        if cfg!(panic = "abort") { "abort" } else { "unwind" },
        shared::describe(),
        include_str!(concat!(env!("OUT_DIR"), "/build_script.txt"))
    );
}

#[cfg(test)]
mod tests {
    // Tests unwind, whatever the profile's `panic` setting.
    #[test]
    #[should_panic]
    fn unwinds() {
        panic!("expected");
    }
}
