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
  # file, from the store: here the file was generated during the build, so
  # the library is in the store. (Where the evaluation may not read it, the
  # error explains what to pass.)
  withoutLib = pkgs.callPackage generatedCargoNix { };
  withoutLibBaseConfig = builtins.tryEval withoutLib.crate2nixConfig.baseConfig;
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16-workspace";
assert cargoNix.crate2nixConfig.featureUnification == "workspace";
assert !withoutLibBaseConfig.success || withoutLibBaseConfig.value == "0.16-workspace";
cargoNix.rootCrate.build
