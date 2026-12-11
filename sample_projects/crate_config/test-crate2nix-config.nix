# Like crate-config.nix, with the recommended crate2nixConfig: the flags for
# all crates and for the binary as layers. `crateConfig = { }` switches off
# crate-config.nix.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crateConfig = { };
  crate2nixConfig = {
    allCrates.extraRustcOpts = [ "--cfg" "crate_config_all" ];
    crates.crate_config.extraRustcOpts = [ "--cfg" "crate_config_root" ];
  };
}).rootCrate.build
