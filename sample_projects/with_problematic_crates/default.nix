{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  # On Darwin, stdenv provides the default Apple SDK (including the
  # Security framework), so no crate overrides are needed anymore.
  generatedBuild = pkgs.callPackage generatedCargoNix { };
in
generatedBuild.rootCrate.build
