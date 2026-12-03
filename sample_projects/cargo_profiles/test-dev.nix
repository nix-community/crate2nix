# The profile chosen for one build.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix { }).rootCrate.build.override {
  cargoProfile = "dev";
}
