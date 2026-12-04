# The `[profile.*]` sections of Cargo.toml apply with
# `applyCargoProfiles = true`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  applyCargoProfiles = true;
}).rootCrate.build
