fn main() {
    #[cfg(target_env = "gnu")]
    println!("{}", env_gnu::NAME);
    #[cfg(target_env = "musl")]
    println!("{}", env_musl::NAME);
    #[cfg(target_env = "p1")]
    println!("{}", env_p1::NAME);
    #[cfg(target_env = "")]
    println!("{}", env_none::NAME);
    #[cfg(not(target_env = "gnu"))]
    println!("{}", not_gnu::NAME);
    println!("Hello, cfg_target_env!");
}
