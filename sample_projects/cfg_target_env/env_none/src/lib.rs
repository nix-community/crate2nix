#[cfg(not(target_env = ""))]
compile_error!("env_none is built for the wrong target_env");

pub const NAME: &str = "env_none";
