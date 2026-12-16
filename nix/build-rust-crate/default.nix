# crate2nix's variant of nixpkgs' `buildRustCrate`.
#
# `./vendored` is a copy of nixpkgs' pkgs/build-support/rust/build-rust-crate
# plus the patches in `./patches` (see ./README.md). This file is crate2nix's
# own layer on top of it: it wires the vendored builder up like nixpkgs'
# pkgs/top-level/all-packages.nix does and marks it, so that features that
# need it can tell it apart from `pkgs.buildRustCrate`.
#
# Part of the "public" API of crate2nix (via tools.nix and the flake).
{}:
let
  upstream = builtins.fromJSON (builtins.readFile ./upstream.json);

  # Attached as `crate2nix` to the builder function and as `passthru.crate2nix`
  # to the derivations that it builds.
  marker = {
    builder = "crate2nix";
    # The nixpkgs revision that `./vendored` is copied from.
    upstreamRev = upstream.rev;
    # The crate2nix-specific features that the builder supports, beyond the
    # arguments of nixpkgs' `buildRustCrate`. Features check for these with
    # `requireFeature`.
    features = [
      # The `doctest` output of test builds (patches/0001-doctests.patch),
      # for `runTests = [ "doc" ]`.
      "doctests"
      # `targetCfgFromRustc` and `defaultTargetCfgFromRustc`
      # (patches/0004-target-cfg-from-rustc.patch).
      "targetCfgFromRustc"
      # `useClippy` with clippy-driver also for the binaries, which
      # build-crate.nix compiles in subshells
      # (patches/0002-export-rustc-driver.patch), for the `clippy` check.
      "clippy"
      # `testKinds`: test builds of only the selected kinds of tests
      # (patches/0006-test-kinds.patch), for `runTests` with a list of kinds.
      "testKinds"
      # `checkOnly`: only check the crate's targets, like `cargo check`
      # (patches/0008-check-only.patch), for the `clippy` and `clippyTests`
      # checks.
      "checkOnly"
    ];
  };

  # Adds the marker to a `buildRustCrate` function (and to the derivations that
  # it builds), also after `.override`.
  withMarker = buildRustCrate:
    buildRustCrate // {
      __functor = _: crate:
        buildRustCrate (crate // {
          passthru = (crate.passthru or { }) // { crate2nix = marker; };
        });
      crate2nix = marker;
      # With the arguments of `buildRustCrate.override` (`lib.makeOverridable`),
      # which also takes a function of the previous arguments.
      override = {
        __functor = _: args: withMarker (buildRustCrate.override args);
        __functionArgs = buildRustCrate.override.__functionArgs or { };
      };
    };
in
rec {
  /* Returns crate2nix's `buildRustCrate` for `pkgs`.

    It is a drop-in replacement for `pkgs.buildRustCrate`: it takes the same
    arguments, supports `.override` with the same arguments, and builds the
    same derivations, except for the changes of ./patches (see README.md).

    Pass it to a `Cargo.nix` as `buildRustCrateForPkgs`.
  */
  buildRustCrateForPkgs = buildRustCrateForPkgsFrom ./vendored;

  /* Returns a `buildRustCrateForPkgs` function that builds with your Rust
    toolchain: crate2nix's `buildRustCrate` with the toolchain as `rustc`,
    `cargo` and `clippy`.

    toolchain: a function from a package set to the toolchain that runs on its
    host platform and compiles for its target platform, e.g.
    `p: p.rust-bin.stable.latest.default` with rust-overlay. It must contain
    `rustc` and `cargo`, and clippy for the clippy checks.

    The toolchain is taken from `pkgs.pkgsBuildHost`, so that it runs on the
    build platform, also when cross-compiling. Proc-macros and build
    dependencies then use the toolchain of a native build.

    It also sets `defaultTargetCfgFromRustc`, as cargo does. That changes the
    derivations of all crates, but so does the toolchain. Undo it with
    `.override { defaultTargetCfgFromRustc = false; }` on the result for a
    package set, which takes the arguments of `pkgs.buildRustCrate.override`.
  */
  buildRustCrateForPkgsWithToolchain = toolchain:
    if !(builtins.isFunction toolchain || toolchain ? __functor) then
      throw ''
        crate2nix: buildRustCrateForPkgsWithToolchain needs a function from a package set to a toolchain, e.g.
          buildRustCrateForPkgsWithToolchain (p: p.rust-bin.stable.latest.default)
      ''
    else
      pkgs:
      let
        rust = toolchain pkgs.pkgsBuildHost;
      in
      (buildRustCrateForPkgs pkgs).override {
        rustc = rust;
        cargo = rust;
        clippy = rust;
        defaultTargetCfgFromRustc = true;
      };

  /* Like `buildRustCrateForPkgs`, but with the builder in the directory
    `vendored` instead of ./vendored. For ./tests.nix.
  */
  buildRustCrateForPkgsFrom = vendored: pkgs:
    let
      inherit (pkgs) lib stdenv pkgsBuildBuild pkgsBuildHost;
      # Mirrors `buildRustCrate` in nixpkgs' pkgs/top-level/all-packages.nix.
      #
      # Returns a true if the builder's rustc was built with support for the target.
      targetAlreadyIncluded = lib.elem stdenv.hostPlatform.rust.rustcTarget (
        lib.splitString "," (
          lib.removePrefix "--target=" (
            lib.elemAt
              (lib.filter
                (
                  f: lib.hasPrefix "--target=" f
                )
                pkgsBuildBuild.rustc.unwrapped.configureFlags) 0
          )
        )
      );
    in
    withMarker (pkgs.callPackage vendored (
      lib.optionalAttrs (stdenv.hostPlatform.libc == null)
        {
          stdenv = pkgs.stdenvNoCC; # Some build targets without libc will fail to evaluate with a normal stdenv.
        }
      // (
        if targetAlreadyIncluded then
        # Optimization
          {
            inherit (pkgsBuildBuild) rustc cargo;
          }
        else
          {
            inherit (pkgsBuildHost) rustc cargo;
          }
      )
    ));

  /* Whether `buildRustCrate` (a function like `pkgs.buildRustCrate`, e.g. the
    result of `buildRustCrateForPkgs pkgs`) is crate2nix's `buildRustCrate`.
  */
  isCrate2nixBuildRustCrate = buildRustCrate:
    builtins.isAttrs buildRustCrate
    && (buildRustCrate.crate2nix.builder or null) == "crate2nix";

  /* Whether `buildRustCrate` supports the crate2nix-specific `feature`. */
  supportsFeature = feature: buildRustCrate:
    isCrate2nixBuildRustCrate buildRustCrate
    && builtins.elem feature buildRustCrate.crate2nix.features;

  /* Returns `buildRustCrate` if it supports the crate2nix-specific `feature`,
    and fails with an explanation otherwise.

    Features that need crate2nix's `buildRustCrate` use this, so that they fail
    with a clear error under `pkgs.buildRustCrate` (or an older crate2nix).
  */
  requireFeature = feature: buildRustCrate:
    if supportsFeature feature buildRustCrate then buildRustCrate
    else
      throw ''
        crate2nix: `${feature}` needs crate2nix's buildRustCrate, but ${
          if isCrate2nixBuildRustCrate buildRustCrate
          then "this version of it does not support it"
          else "`buildRustCrateForPkgs` returns a different one, e.g. `pkgs.buildRustCrate`"
        }.
        Use crate2nix's, e.g. by passing
          buildRustCrateForPkgs = crate2nix.tools.''${system}.buildRustCrateForPkgs;
        to your Cargo.nix. See
        https://nix-community.github.io/crate2nix/30_building/50_build_rust_crate/
      '';

  inherit marker;
}
