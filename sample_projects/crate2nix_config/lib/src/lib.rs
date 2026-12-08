/// Whether this crate was compiled with `--cfg c2n_local`.
pub fn local() -> bool {
    cfg!(c2n_local)
}

/// Whether this crate was compiled with `--cfg c2n_root`.
pub fn root() -> bool {
    cfg!(c2n_root)
}

/// `C2N_LIB_ENV` when this crate was compiled.
pub fn env() -> &'static str {
    option_env!("C2N_LIB_ENV").unwrap_or("unset")
}
