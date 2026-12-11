# `crate2nixConfigFile = null` ignores crate2nix-config.nix.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  # A file that is passed must exist.
  withFile = file: (pkgs.callPackage generatedCargoNix {
    crate2nixConfigFile = file;
  }).rootCrate.build.drvPath;
in
# The same file, passed, works: the failure is about the missing file.
assert (builtins.tryEval (withFile ./crate2nix-config.nix)).success;
assert !(builtins.tryEval (withFile ./does-not-exist.nix)).success;
(pkgs.callPackage generatedCargoNix {
  crate2nixConfigFile = null;
}).rootCrate.build
