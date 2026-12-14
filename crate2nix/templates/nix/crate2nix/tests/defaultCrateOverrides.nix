{ lib, pkgs, crate2nix }:
# Which crate overrides apply, also when cross-compiling (#266).
let
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crates = {
    "root" = crate "root" {
      buildDependencies = [
        { name = "build_dep"; packageId = "build_dep"; }
      ];
    };
    "build_dep" = crate "build_dep" { };
  };

  # A package set that cross-compiles from this platform.
  pkgsCross = pkgs.pkgsCross.${if pkgs.stdenv.hostPlatform.isAarch64 then "gnu64" else "aarch64-multiplatform"};

  # Like `pkgs`, but `callPackage` passes `defaultCrateOverrides` the way
  # nixpkgs releases up to 25.05 do when cross-compiling: spliced, as a copy
  # with copies of the functions, which is the one of `__splicedPackages`.
  withSplicedOverrides =
    pkgs':
    let
      spliced = lib.mapAttrs (_: override: override) pkgs'.defaultCrateOverrides;
    in
    pkgs' // {
      __splicedPackages = (pkgs'.__splicedPackages or { }) // {
        defaultCrateOverrides = spliced;
      };
    };

  # A stand-in for `buildRustCrate` that returns which crate override applied
  # to a crate, on which platform, instead of a derivation. Like
  # `buildRustCrate`, it takes the crate overrides from its
  # `defaultCrateOverrides` argument, which `.override` changes.
  fakeBuildRustCrate =
    pkgs':
    lib.makeOverridable
      ({ defaultCrateOverrides }: crateConfig: {
        inherit (crateConfig) crateName;
        platform = pkgs'.stdenv.hostPlatform.config;
        appliedOverride = ((defaultCrateOverrides.${crateConfig.crateName} or (_: { })) crateConfig).marker or "none";
        buildDependencies = crateConfig.buildDependencies or [ ];
      })
      { inherit (pkgs') defaultCrateOverrides; };
  markOverrides = marker: {
    root = _: { inherit marker; };
    build_dep = _: { inherit marker; };
  };
  # As in the documentation: crate overrides set with
  # `buildRustCrate.override`.
  userBuildRustCrateForPkgs =
    pkgs': (fakeBuildRustCrate pkgs').override {
      defaultCrateOverrides = pkgs'.defaultCrateOverrides // markOverrides "user";
    };

  # Cargo.nix with these crates, called with `pkgs'.callPackage`, which passes
  # `pkgs` and `defaultCrateOverrides`, spliced as by older nixpkgs if
  # `spliced`.
  cargoNixWith =
    { pkgs'
    , spliced ? false
    , buildRustCrateForPkgs ? fakeBuildRustCrate
    , defaultCrateOverrides ? null
    }:
    pkgs'.callPackage ./cargoNixInternal.nix ({
      inherit crates buildRustCrateForPkgs;
      rootFeatures = [ "default" ];
      workspaceMemberIds = [ "root" ];
    }
    // lib.optionalAttrs spliced (
      let
        splicedPkgs = withSplicedOverrides pkgs';
      in
      {
        pkgs = splicedPkgs;
        inherit (splicedPkgs.__splicedPackages) defaultCrateOverrides;
      }
    )
    // lib.optionalAttrs (defaultCrateOverrides != null) { inherit defaultCrateOverrides; });
  # The root crate and its build dependency, as `rootCrate.build` builds them.
  builtWith =
    args:
    let
      root = (cargoNixWith args).buildRustCrateWithFeatures { packageId = "root"; };
      describe = crate: { inherit (crate) crateName platform appliedOverride; };
    in
    [ (describe root) ] ++ map describe root.buildDependencies;
  expectedWith =
    { pkgs', override }: [
      { crateName = "root"; platform = pkgs'.stdenv.hostPlatform.config; appliedOverride = override; }
      { crateName = "build_dep"; platform = pkgs'.stdenv.buildPlatform.config; appliedOverride = override; }
    ];

  testsFor =
    name: pkgs':
    {
      # The documented way to add crate overrides.
      "testBuildRustCrateOverrides${name}" = {
        expr = builtWith { inherit pkgs'; buildRustCrateForPkgs = userBuildRustCrateForPkgs; };
        expected = expectedWith { inherit pkgs'; override = "user"; };
      };
      "testBuildRustCrateOverrides${name}SplicedDefaults" = {
        expr = builtWith { inherit pkgs'; spliced = true; buildRustCrateForPkgs = userBuildRustCrateForPkgs; };
        expected = expectedWith { inherit pkgs'; override = "user"; };
      };
      # The `defaultCrateOverrides` argument of Cargo.nix.
      "testCargoNixDefaultCrateOverrides${name}" = {
        expr = builtWith {
          inherit pkgs'; spliced = true;
          defaultCrateOverrides = pkgs'.defaultCrateOverrides // markOverrides "argument";
        };
        expected = expectedWith { inherit pkgs'; override = "argument"; };
      };
      # `crateOverrides` of `rootCrate.build.override`.
      "testBuildCrateOverrides${name}" = {
        expr =
          let
            root = ((cargoNixWith { inherit pkgs'; spliced = true; }).buildRustCrateWithFeatures {
              packageId = "root";
            }).override { crateOverrides = pkgs'.defaultCrateOverrides // markOverrides "build"; };
          in
          [ root.appliedOverride (builtins.head root.buildDependencies).appliedOverride ];
        expected = [ "build" "build" ];
      };
    };
in
testsFor "Native" pkgs // testsFor "CrossCompiling" pkgsCross
