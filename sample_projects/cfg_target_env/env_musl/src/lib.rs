#[cfg(not(target_env = "musl"))]
compile_error!("env_musl is built for the wrong target_env");

pub const NAME: &str = "env_musl";
