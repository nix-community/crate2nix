#[cfg(not(target_env = "p1"))]
compile_error!("env_p1 is built for the wrong target_env");

pub const NAME: &str = "env_p1";
