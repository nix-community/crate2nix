# Picked up by the generated Cargo.nix next to it as its `crateConfig`
# argument: `--cfg crate_config_all` for every crate, `--cfg crate_config_root`
# only for the binary.
{ lib }:
crate: {
  extraRustcOpts = [ "--cfg" "crate_config_all" ]
    ++ lib.optionals (crate.crateName == "crate_config") [ "--cfg" "crate_config_root" ];
}
