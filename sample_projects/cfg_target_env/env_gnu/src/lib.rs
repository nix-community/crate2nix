#[cfg(not(target_env = "gnu"))]
compile_error!("env_gnu is built for the wrong target_env");

pub const NAME: &str = "env_gnu";
