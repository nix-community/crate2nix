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
  # See mk-crate2nix.nix.
, sourceInfo ? null
}:
let
  cargoNix = callPackage cargoNixPath { inherit release; };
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
        # crate2nix's Nix library in the store, the default for a Cargo.nix
        # that doesn't embed it (`--no-embed-lib`).
        CRATE2NIX_LIB = import ../nix/crate2nix-lib.nix;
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
    nix-prefetch-git release rootCrate sourceInfo;
}
