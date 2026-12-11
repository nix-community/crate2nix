# Provided by callPackage or also directly usable via nix-build with defaults.
{ pkgs ? (
    import (builtins.fetchTree (import ../nix/flakeInput.nix "nixpkgs")) { }
  )
, stdenv ? pkgs.stdenv
, lib ? pkgs.lib
, symlinkJoin ? pkgs.symlinkJoin
, makeWrapper ? pkgs.makeWrapper
, defaultCrateOverrides ? pkgs.defaultCrateOverrides
, nix ? pkgs.nix
, cargo ? pkgs.cargo
, libsecret ? pkgs.libsecret
, callPackage ? pkgs.callPackage
, nix-prefetch-git ? pkgs.nix-prefetch-git
  # Seperate arguements that are NOT filled by callPackage.
, cargoNixPath ? ./Cargo.nix
, release ? true
}:
let
  cargoNix = callPackage cargoNixPath { inherit release; };
  crate2nixConfigLib = builtins.path {
    path = ./templates/nix/crate2nix/config.nix;
    name = "crate2nix-config-lib.nix";
  };
  withoutTemplates = name: type:
    let
      baseName = builtins.baseNameOf (builtins.toString name);
    in
      !(baseName == "templates" && type == "directory");
  rootCrate = cargoNix.rootCrate.build.override {
    testCrateFlags = [
      "--skip nix_integration_tests"
    ];
    crateOverrides = defaultCrateOverrides // {
      crate2nix = { src, ... }: {
        # The crate2nixConfig library in the store, the default for a
        # Cargo.nix generated with a base config (`--base-config`).
        CRATE2NIX_CONFIG_LIB = crate2nixConfigLib;
        src =
          if release
          then src
          else
            lib.cleanSourceWith {
              filter = withoutTemplates;
              inherit src;
            };
        dontFixup = !release;
      };
    };
  };
in
import ./mk-crate2nix.nix {
  inherit pkgs stdenv lib symlinkJoin makeWrapper nix cargo libsecret
    nix-prefetch-git release rootCrate;
}
