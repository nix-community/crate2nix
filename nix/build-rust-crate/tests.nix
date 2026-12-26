# Checks for crate2nix's vendored buildRustCrate, part of `nix flake check`
# via ../../tests.nix.
#
# The tests that build sample projects with it are in ../../tests.nix
# (`*_crate2nixBuildRustCrate`).
{ pkgs
, lib ? pkgs.lib
  # The flake's nixpkgs input, if available. Used instead of fetching the
  # vendored nixpkgs revision again if it is the same.
, nixpkgs ? null
}:
let
  buildRustCrateLib = import ./. { };
  inherit (buildRustCrateLib) buildRustCrateForPkgs;

  upstream = lib.importJSON ./upstream.json;
  # Fetched by a derivation and not by `builtins.fetchTree`, which downloads
  # and unpacks all of nixpkgs whenever the checks are evaluated on a machine
  # without it. Don't import from it here, that would fetch it again during
  # evaluation.
  upstreamNixpkgs =
    if builtins.isAttrs nixpkgs && (nixpkgs.narHash or null) == upstream.narHash
    then nixpkgs
    else
      pkgs.fetchFromGitHub {
        # The store path of the flake input.
        name = "source";
        owner = "NixOS";
        repo = "nixpkgs";
        inherit (upstream) rev;
        hash = upstream.narHash;
      };
  upstreamDir = "${upstreamNixpkgs}/pkgs/build-support/rust/build-rust-crate";

  patches = lib.sort lib.lessThan (lib.filter (lib.hasSuffix ".patch")
    (builtins.attrNames (builtins.readDir ./patches)));

  # The patches that change the derivations of crates built with the default
  # arguments, e.g. of crate2nix's dependencies (see
  # buildRustCrate_sameDerivationsAsUpstream). Keep them at the end of the
  # series, so that the other patches apply without them.
  derivationChangingPatches = [
    # The metadata of all crates.
    "0009-metadata-hash.patch"
    # lib.sh, which is part of the build script of all crates.
    "0010-own-proc-macro.patch"
    # lib.sh and the build script of all crates.
    "0013-cargo-crate-name.patch"
    # The configure phase of all crates.
    "0014-reproducible-build-scripts.patch"
    # The configure phase of all crates.
    "0015-link-dependencies-at-once.patch"
  ];

  # Shell commands that apply `patches` to the directory `dir`.
  applyPatches = dir: patches: lib.concatMapStringsSep "\n"
    (p: ''
      echo "Applying ${p}"
      patch --forward --no-backup-if-mismatch -p1 -d ${dir} < ${./patches + "/${p}"}
    '')
    patches;

  # The upstream directory with all patches but `derivationChangingPatches`.
  vendoredWithoutDerivationChanges = pkgs.runCommand "build-rust-crate-without-derivation-changes"
    {
      nativeBuildInputs = [ pkgs.buildPackages.patch ];
    } ''
    cp -r ${upstreamDir} $out
    chmod -R u+w $out
    ${applyPatches "$out" (lib.subtractLists derivationChangingPatches patches)}
  '';

  # pkgs with crate2nix's buildRustCrate as `buildRustCrate`, so that code
  # which uses `pkgs.buildRustCrate` (or that of `pkgsCross.*`,
  # `buildPackages`, ...) uses it.
  pkgsWithVendoredBuilder = pkgs.extend (final: prev: {
    buildRustCrate = buildRustCrateForPkgs final;
    buildRustCrateHelpers = final.callPackage ./vendored/helpers.nix { };
  });
in
{
  # ./vendored is exactly the upstream directory + ./patches, so that the
  # patch series describes all changes (see ./update.sh).
  buildRustCrate_vendoredIsUpstreamPlusPatches = pkgs.runCommand "build-rust-crate-vendored-is-upstream-plus-patches"
    {
      nativeBuildInputs = [ pkgs.buildPackages.patch ];
    } ''
    cp -r ${upstreamDir} expected
    chmod -R u+w expected
    ${applyPatches "expected" patches}
    diff -ruN expected ${./vendored}
    diff -u ${upstreamNixpkgs}/COPYING ${./COPYING}
    touch $out
  '';

  # The tests of nixpkgs (pkgs/build-support/rust/build-rust-crate/test), run
  # against the vendored builder.
  buildRustCrate_upstreamTests =
    (pkgsWithVendoredBuilder.callPackage ./vendored/test { }).test;

  # Apart from `derivationChangingPatches`, the patches only change builds
  # with arguments that are off by default and crates whose `links` key
  # differs from their name (so far), so crate2nix's buildRustCrate without
  # `derivationChangingPatches` must produce exactly the derivations of
  # `buildRustCrate` in the nixpkgs revision that it is copied from. This also
  # checks that ./default.nix wires up the vendored builder like nixpkgs'
  # all-packages.nix does.
  #
  # ./same-derivations.nix computes both lists of derivation paths. It is
  # evaluated in the sandbox, so that evaluating this check needs neither
  # another nixpkgs nor an import from the derivation
  # `vendoredWithoutDerivationChanges`.
  buildRustCrate_sameDerivationsAsUpstream =
    let
      src = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions [
          ./default.nix
          ./same-derivations.nix
          ./upstream.json
          (lib.fileset.difference ../../crate2nix (lib.fileset.maybeMissing ../../crate2nix/target))
        ];
      };
    in
    pkgs.runCommand "build-rust-crate-same-derivations-as-upstream"
      {
        nativeBuildInputs = [ pkgs.buildPackages.jq pkgs.buildPackages.nix ];
      } ''
      export HOME=$TMPDIR NIX_CONF_DIR=$TMPDIR
      # Only computes the paths, without a store.
      nix-instantiate --eval --strict --json --readonly-mode --store dummy:// \
        ${src}/nix/build-rust-crate/same-derivations.nix \
        --argstr nixpkgs ${upstreamNixpkgs} \
        --argstr system ${pkgs.stdenv.hostPlatform.system} \
        --argstr vendored ${vendoredWithoutDerivationChanges} >paths.json
      jq -r '.expected[]' paths.json >expected
      jq -r '.actual[]' paths.json >actual
      test -s expected
      if ! diff -u expected actual; then
        echo "crate2nix's buildRustCrate without ${toString derivationChangingPatches} does not produce the derivations of nixpkgs ${upstream.rev}, see above" >&2
        exit 1
      fi
      jq -c .actual paths.json >$out
    '';
}
