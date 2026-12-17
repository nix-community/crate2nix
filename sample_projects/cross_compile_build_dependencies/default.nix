# Cross-compiled to wasm32-wasip1, which isn't `unix`: alice, a build
# dependency, is built for the build platform, where its
# `cfg(unix)` dependency bob applies.
#
# `pkgs` comes from `callPackage` (the build platform's): the cross package
# set is made from it, so that the test can't silently build natively.
{ generatedCargoNix
, pkgs
, lib
}:
let
  crossPkgs = pkgs.pkgsCross.wasi32;
  build = (crossPkgs.callPackage generatedCargoNix { }).rootCrate.build;
in
assert lib.assertMsg
  (build.stdenv.hostPlatform.config != pkgs.stdenv.hostPlatform.config)
  "cross_compile_build_dependencies: not cross-compiled";
build
