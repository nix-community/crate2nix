# Build crate2nix from the pre-resolved JSON output, dogfooding the JSON path.
{ pkgs ? (
    import (builtins.fetchTree (import ../nix/flakeInput.nix "nixpkgs")) { }
  )
, stdenv ? pkgs.stdenv
, lib ? pkgs.lib
, symlinkJoin ? pkgs.symlinkJoin
, makeWrapper ? pkgs.makeWrapper
, nix ? pkgs.nix
, cargo ? pkgs.cargo
, libsecret ? pkgs.libsecret
, nix-prefetch-git ? pkgs.nix-prefetch-git
, release ? true
  # See mk-crate2nix.nix.
, sourceInfo ? null
}:
let
  cargoNix = import ../lib/build-from-json.nix {
    inherit pkgs lib stdenv;
    src = ./.;
    resolvedJson = ./Cargo.json;
    # As in default.nix: crate2nix's Nix library in the store, the default
    # for a Cargo.nix that doesn't embed it (`--no-embed-lib`).
    defaultCrateOverrides = pkgs.defaultCrateOverrides // {
      crate2nix = _: {
        CRATE2NIX_LIB = import ../nix/crate2nix-lib.nix;
      };
    };
  };
in
import ./mk-crate2nix.nix {
  inherit pkgs stdenv lib symlinkJoin makeWrapper nix cargo libsecret
    nix-prefetch-git release sourceInfo;
  rootCrate = cargoNix.rootCrate.build;
}
