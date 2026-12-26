# The derivation paths of crate2nix itself (../../crate2nix/Cargo.nix) and of
# its direct dependencies, `expected` with the `buildRustCrate` of `nixpkgs`
# and `actual` with the builder in the directory `vendored`, wired up by
# ./default.nix. Nothing is built. ./tests.nix evaluates this in the sandbox.
{ nixpkgs
, system
, vendored
}:
let
  inherit (import ./. { }) buildRustCrateForPkgsFrom;

  upstreamPkgs = import nixpkgs {
    inherit system;
    config = { };
    overlays = [ ];
  };
  cargoNix = pkgs: buildRustCrateForPkgs:
    import ../../crate2nix/Cargo.nix {
      inherit pkgs buildRustCrateForPkgs;
    };
  drvPathsFor = pkgs: buildRustCrateForPkgs:
    let
      inherit (cargoNix pkgs buildRustCrateForPkgs) rootCrate;
      crate = rootCrate.build;
    in
    [ crate.drvPath ] ++ map (d: d.drvPath) (crate.dependencies ++ crate.buildDependencies)
    # Test builds, too, as long as they don't build doctests.
    ++ [ rootCrate.testBuildOnly.drvPath ];
  # Native and cross-compiled (which also uses buildPackages for build
  # dependencies and proc-macros).
  drvPaths = buildRustCrateForPkgs:
    drvPathsFor upstreamPkgs buildRustCrateForPkgs
    ++ drvPathsFor upstreamPkgs.pkgsCross.aarch64-multiplatform buildRustCrateForPkgs;
in
{
  expected = drvPaths (pkgs: pkgs.buildRustCrate);
  actual = drvPaths (buildRustCrateForPkgsFrom vendored);
}
