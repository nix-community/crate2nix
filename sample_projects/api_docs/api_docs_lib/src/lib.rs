//! The library of the API docs sample. It wraps
//! [`DepType`](api_docs_dep::DepType) of its dependency.

/// Wraps a [`DepType`](api_docs_dep::DepType), see [`api_docs_dep`].
#[api_docs_macro::documented]
pub struct Wrapper(pub api_docs_dep::DepType);

/// A value of a dependency whose library has `doc = false`.
///
/// The doctests get the rustdocflags of .cargo/config.toml, too:
///
/// ```
/// #[cfg(not(from_cargo_config))]
/// compile_error!("without the rustdocflags of .cargo/config.toml");
/// assert_eq!(api_docs_lib::hidden_value(), 42);
/// ```
pub fn hidden_value() -> u32 {
    api_docs_hidden::VALUE
}

/// Only with the feature `extra`.
#[cfg(feature = "extra")]
pub fn extra_item() {}

/// Only with `--cfg docs_flag` in `doc.rustdocFlags`.
#[cfg(docs_flag)]
pub fn flagged_item() {}

/// Only with the rustdocflags of .cargo/config.toml.
#[cfg(from_cargo_config)]
pub fn cargo_config_item() {}

/// Documented with `API_DOCS_ENV` of crate2nixConfig's `env`, which rustdoc
/// gets as rustc does:
#[doc = env!("API_DOCS_ENV")]
pub struct FromEnv;
