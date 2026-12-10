# Like override-root-features.nix, with the recommended crate2nixConfig:
# `rootFeatures` as an option.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }, generatedCargoNix }:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.rootFeatures = [ "default" "do_not_activate" ];
}).rootCrate.build
