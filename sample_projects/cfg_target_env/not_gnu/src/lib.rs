#[cfg(not(not(target_env = "gnu")))]
compile_error!("not_gnu is built for the wrong target_env");

pub const NAME: &str = "not_gnu";
