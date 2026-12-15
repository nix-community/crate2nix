{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  instantiatedBuild = pkgs.callPackage generatedCargoNix { };
in
instantiatedBuild.workspaceMembers.ext.build.override {
  runTests = true;
}
