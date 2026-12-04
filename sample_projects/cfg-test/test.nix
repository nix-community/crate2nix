{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix { }
, buildRustCrateForPkgs ? pkgs: pkgs.buildRustCrate
}:
let
  instantiatedBuild = pkgs.callPackage generatedCargoNix { inherit buildRustCrateForPkgs; };
in
instantiatedBuild.rootCrate.build.override {
  runTests = true;
  testInputs = [ pkgs.cowsay ];
}
