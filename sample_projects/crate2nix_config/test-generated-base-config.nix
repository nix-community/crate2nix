# A Cargo.nix generated with `--base-config 0.16-workspace` (see tests.nix)
# takes crate2nix's library rather than embedding it, and uses that base
# config.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  tools = pkgs.callPackage ../../tools.nix { };
  cargoNix = pkgs.callPackage generatedCargoNix { crate2nixLib = tools; };
  # Without the library, it explains what to pass.
  withoutLib = pkgs.callPackage generatedCargoNix { };
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16-workspace";
assert cargoNix.crate2nixConfig.featureUnification == "workspace";
assert !(builtins.tryEval withoutLib.rootCrate.build.drvPath).success;
cargoNix.rootCrate.build
