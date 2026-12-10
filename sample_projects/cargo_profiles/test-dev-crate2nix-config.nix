# Like test-dev.nix, with the recommended crate2nixConfig: the profile as an
# option instead of `.override { cargoProfile = ...; }`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.cargoProfile = "dev";
}).rootCrate.build
