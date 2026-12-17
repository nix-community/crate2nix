# `baseConfig` chooses pre-configured defaults; a module still
# overrides them, also without `lib.mkDefault`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  cargoNix = pkgs.callPackage generatedCargoNix {
    crate2nixConfig = {
      baseConfig = "0.16";
      cargoProfileDefaults = false;
    };
  };
  config = cargoNix.crate2nixConfig;
in
assert config.featureUnification == "workspace";
assert config.applyCargoProfiles == true;
assert config.cargoProfileDefaults == false;
assert config.testCargoProfile == "test";
# The library is embedded, without crate2nix's buildRustCrate.
assert !(cargoNix.rootCrate.build ? crate2nix);
assert cargoNix.crate2nixConfigCrates."crate2nix_config_lib@0.1.0".normal.capLints == "warn";
cargoNix.rootCrate.build
