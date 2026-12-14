# A custom profile with `panic = "abort"` and LTO, chosen with the
# `cargoProfile` option. The tests still unwind.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.cargoProfile = "release-abort";
}).rootCrate.build.override {
  runTests = true;
}
