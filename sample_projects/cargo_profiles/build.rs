use std::path::Path;

fn main() {
    let out_dir = std::env::var("OUT_DIR").unwrap();
    std::fs::write(
        Path::new(&out_dir).join("build_script.txt"),
        format!(
            "debug_assertions={} rustflags={} shared=[{}] PROFILE={}",
            cfg!(debug_assertions),
            cfg!(profile_rustflags),
            shared::describe(),
            std::env::var("PROFILE").unwrap()
        ),
    )
    .unwrap();
}
