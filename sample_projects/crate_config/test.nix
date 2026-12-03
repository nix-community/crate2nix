# An explicit `crateConfig` argument takes the place of crate-config.nix.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crateConfig = { extraRustcOpts = [ "--cfg" "crate_config_all" ]; };
}).rootCrate.build
