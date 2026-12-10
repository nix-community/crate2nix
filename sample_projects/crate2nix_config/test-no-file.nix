# `crate2nixConfigFile = null` ignores crate2nix-config.nix.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  # A file that is passed must exist.
  missing = pkgs.callPackage generatedCargoNix {
    crate2nixConfigFile = ./does-not-exist.nix;
  };
in
assert !(builtins.tryEval missing.rootCrate.build.drvPath).success;
(pkgs.callPackage generatedCargoNix {
  crate2nixConfigFile = null;
}).rootCrate.build
