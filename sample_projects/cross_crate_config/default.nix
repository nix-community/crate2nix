# Cross-compiled with crate2nixConfig: crate2nix-config.nix sets environment
# variables of a crate built for the target and of a build dependency built
# for the build platform, and `toolchain.file` alone chooses the toolchain
# from `pkgs.rust-bin` (#404). Checks that both crates got the settings of
# their own platform.
{ pkgs
, lib
, generatedCargoNix
}:
let
  # A stand-in for rust-overlay's overlay, whose `pkgs.rust-bin` gives
  # `toolchain.file` its toolchain: nixpkgs' rustc and cargo, which
  # nixpkgs' binary cache has for the cross target.
  withRustBin = pkgs.extend (final: _: {
    rust-bin.fromRustupToolchainFile = file:
      assert baseNameOf file == "rust-toolchain.toml";
      final.symlinkJoin {
        name = "rust-toolchain-${final.stdenv.targetPlatform.config}";
        paths = [ final.rustc final.cargo ];
      };
  });
  crossPkgs = withRustBin.pkgsCross.${
  if pkgs.stdenv.hostPlatform.isAarch64 then "gnu64" else "aarch64-multiplatform"
  };
  build = (crossPkgs.callPackage generatedCargoNix {
    crate2nixConfig.toolchain.file = ./rust-toolchain.toml;
  }).rootCrate.build;
  target = crossPkgs.stdenv.hostPlatform.config;
  buildPlatform = crossPkgs.stdenv.buildPlatform.config;
in
assert lib.assertMsg (target != buildPlatform) "cross_crate_config: not cross-compiled";
pkgs.runCommand "cross_crate_config" { } ''
  bin=${build}/bin/cross_crate_config
  grep -q 'target=${target}' $bin
  grep -q 'build=${buildPlatform}' $bin
  mkdir $out
  echo "$bin: target=${target} build=${buildPlatform}" > $out/check.log
''
