# `baseConfig` chooses pre-configured defaults; a passed argument still wins.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  cargoNix = pkgs.callPackage generatedCargoNix {
    cargoProfileDefaults = false;
    crate2nixConfig.baseConfig = "0.16-workspace";
  };
  config = cargoNix.crate2nixConfig;
in
assert config.featureUnification == "workspace";
assert config.applyCargoProfiles == true;
assert config.cargoProfileDefaults == false;
assert cargoNix.crate2nixConfigCrates."crate2nix_config_lib@0.1.0".normal.capLints == "warn";
cargoNix.rootCrate.build
