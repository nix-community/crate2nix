# The `toolchain` options of crate2nixConfig.
{ pkgs, lib, ... }:
let
  configLib = import ../config.nix { inherit lib; };
  pkgsCross = pkgs.pkgsCross.${
  if pkgs.stdenv.hostPlatform.isAarch64 then "gnu64" else "aarch64-multiplatform"
  };
  build = pkgs.stdenv.hostPlatform.rust.rustcTarget;
  target = pkgsCross.stdenv.hostPlatform.rust.rustcTarget;

  # A toolchain that says where it comes from, and the platforms.
  fake = from: p: p.writeTextDir "toolchain" "${from} ${p.stdenv.hostPlatform.rust.rustcTarget} ${p.stdenv.targetPlatform.rust.rustcTarget}"
    // { inherit from; host = p.stdenv.hostPlatform.rust.rustcTarget; target = p.stdenv.targetPlatform.rust.rustcTarget; };
  rustBin = p: {
    stable.latest.default = fake "rust-bin stable" p;
    fromRustupToolchainFile = file: fake "rust-bin ${baseNameOf file}" p;
  };
  rustOverlay.lib.mkRustBin = {}: rustBin;
  fenix.packages = lib.genAttrs [ pkgs.stdenv.hostPlatform.system ] (_: {
    stable.defaultToolchain = fake "fenix stable" pkgs;
    targets.${target}.stable.rust-std = "std";
    combine = parts: fake "fenix stable + ${toString (builtins.tail parts)}" pkgs;
    fromToolchainFile = { file, sha256 ? "none" }: fake "fenix ${baseNameOf file} ${sha256}" pkgs;
  });

  builderFor = modules: p:
    let
      values = configLib.argumentValues (configLib.evaluate {
        modules = lib.toList modules ++ [
          (configLib.argumentsModule {
            values = {
              # Returns the arguments of `override`.
              buildRustCrateForPkgs = _: {
                override = {
                  __functor = _: args: args;
                  __functionArgs = { rustc = true; cargo = true; clippy = true; };
                };
              };
            };
            passed = { };
          })
        ];
        inherit pkgs;
      }).config;
    in
    values.buildRustCrateForPkgs p;
  toolchainFor = module: p:
    let args = builderFor module p; in
    assert args.rustc == args.cargo && args.rustc == args.clippy;
    { inherit (args.rustc) from host target; };
  fails = module: !(builtins.tryEval (builderFor module pkgs).rustc.from).success;
  file = /some/rust-toolchain.toml;
in
{
  # It runs on the build platform and compiles for the target; proc-macros and
  # build dependencies get that of a native build.
  testPackageSets = {
    expr = lib.mapAttrs (_: toolchainFor { toolchain.package = fake "package"; }) {
      native = pkgs;
      cross = pkgsCross;
      crossBuildPackages = pkgsCross.buildPackages;
    };
    expected = {
      native = { from = "package"; host = build; target = build; };
      cross = { from = "package"; host = build; inherit target; };
      crossBuildPackages = { from = "package"; host = build; target = build; };
    };
  };

  testSources = {
    expr = lib.mapAttrs (_: toolchain: (toolchainFor { inherit toolchain; } pkgs).from) {
      rustOverlay = { inherit rustOverlay; };
      rustOverlayFile = { inherit rustOverlay file; };
      fenix = { inherit fenix; };
      fenixFile = { inherit fenix file; sha256 = "hash"; };
      fenixFileWithoutHash = { inherit fenix file; };
      packageWins = { inherit rustOverlay file; package = fake "package"; };
    };
    expected = {
      rustOverlay = "rust-bin stable";
      rustOverlayFile = "rust-bin rust-toolchain.toml";
      fenix = "fenix stable";
      fenixFile = "fenix rust-toolchain.toml hash";
      fenixFileWithoutHash = "fenix rust-toolchain.toml none";
      packageWins = "package";
    };
  };

  # With fenix, the standard library of the target is added.
  testFenixCross = {
    expr = (toolchainFor { toolchain.fenix = fenix; } pkgsCross).from;
    expected = "fenix stable + std";
  };

  # `file` alone uses the overlay of `pkgs`.
  testFileWithOverlay = {
    expr = (toolchainFor { toolchain.file = file; } (pkgs // { pkgsBuildHost = pkgs // { rust-bin = rustBin pkgs; }; })).from;
    expected = "rust-bin rust-toolchain.toml";
  };

  testErrors = {
    expr = {
      fileWithoutSource = fails { toolchain.file = file; };
      bothSources = fails { toolchain = { inherit rustOverlay fenix; }; };
      withoutOverride = fails [{ toolchain.package = fake "package"; buildRustCrateForPkgs = _: (_: { }); }];
    };
    expected = { fileWithoutSource = true; bothSources = true; withoutOverride = true; };
  };

  # Without `toolchain`, the builder is the same.
  testNoToolchain = {
    expr = builderFor { } pkgs ? override;
    expected = true;
  };
}
