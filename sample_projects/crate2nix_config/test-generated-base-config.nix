# A Cargo.nix generated with `--base-config 0.16-workspace` (see tests.nix)
# takes crate2nix's library rather than embedding it, and uses that base
# config.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  tools = pkgs.callPackage ../../tools.nix { };
  cargoNix = pkgs.callPackage generatedCargoNix { crate2nixLib = tools; };
  # Without it, the library of the (Nix-built) crate2nix that generated the
  # file, from the store. Pure evaluation (flakes) can't read it: then the
  # error explains what to pass.
  withoutLib = pkgs.callPackage generatedCargoNix { };
  pure = !(builtins ? currentSystem);
  withoutLibWorks = (builtins.tryEval withoutLib.crate2nixConfig.baseConfig).success;
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16-workspace";
assert cargoNix.crate2nixConfig.featureUnification == "workspace";
assert withoutLibWorks == !pure;
cargoNix.rootCrate.build
