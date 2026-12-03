# Builds `app` with a `crateConfig` that drops the dependencies of the
# workspace-hack crate: `broken` is not built, but `lib1` still gets the
# `extra` feature that only the workspace-hack enables.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
let
  inherit (pkgs) lib;
  cargoNix = pkgs.callPackage generatedCargoNix {
    crateConfig = crate: lib.optionalAttrs (crate.crateName == "workspace-hack") {
      dependencies = [ ];
      buildDependencies = [ ];
    };
  };
in
cargoNix.workspaceMembers.app.build
