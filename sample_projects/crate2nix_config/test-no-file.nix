# `crate2nixConfigFile = null` ignores crate2nix-config.nix.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfigFile = null;
}).rootCrate.build
