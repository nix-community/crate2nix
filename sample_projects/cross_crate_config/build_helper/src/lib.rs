//! A build dependency: built for the build platform.

/// Set by crate2nix-config.nix, with the package set of the build platform.
pub const VALUE: &str = env!("BUILD_HELPER_ENV");
