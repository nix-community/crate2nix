# The profile chosen for one build, which applies the profiles to it.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix { }).rootCrate.build.override {
  cargoProfile = "dev";
}
