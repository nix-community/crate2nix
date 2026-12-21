fn main() {
    println!(
        "main: debug_assertions={} panic={} rustflags={}; shared: {}; build script: {}",
        cfg!(debug_assertions),
        if cfg!(panic = "abort") { "abort" } else { "unwind" },
        cfg!(profile_rustflags),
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

    // How the tests were built; shown with `--nocapture`.
    #[test]
    fn describe() {
        println!(
            "tests: debug_assertions={}; shared: {}; build script: {}",
            cfg!(debug_assertions),
            shared::describe(),
            include_str!(concat!(env!("OUT_DIR"), "/build_script.txt"))
        );
    }
}
