# Crate settings for a crate built for the target and for one built for the
# build platform: `pkgs` is the package set of each (#404).
{ pkgs, ... }:
{
  crates.cross_crate_config.env.CROSS_CRATE_CONFIG_ENV = "target=${pkgs.stdenv.hostPlatform.config}";
  crates.build_helper.env.BUILD_HELPER_ENV = "build=${pkgs.stdenv.hostPlatform.config}";
}
