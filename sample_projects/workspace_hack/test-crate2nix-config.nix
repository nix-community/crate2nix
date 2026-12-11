# Like test.nix, with the recommended crate2nixConfig: `dropDependencies`
# instead of a `crateConfig` function.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.crates.workspace-hack.dropDependencies = true;
}).workspaceMembers.app.build
