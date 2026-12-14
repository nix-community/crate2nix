# Builds `app` with `dropDependencies` for the workspace-hack crate: `broken`
# is not built, but `lib1` still gets the `extra` feature that only the
# workspace-hack enables.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.crates.workspace-hack.dropDependencies = true;
}).workspaceMembers.app.build
