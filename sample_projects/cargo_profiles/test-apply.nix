# The `[profile.*]` sections of Cargo.toml apply with
# `applyCargoProfiles = true`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.applyCargoProfiles = true;
}).rootCrate.build
