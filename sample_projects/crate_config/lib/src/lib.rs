/// Whether this crate was compiled with `--cfg crate_config_all`.
pub fn all() -> bool {
    cfg!(crate_config_all)
}

/// Whether this crate was compiled with `--cfg crate_config_root`.
pub fn root() -> bool {
    cfg!(crate_config_root)
}
