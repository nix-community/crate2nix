# crate2nix's flake-parts module (nix/flake-module.nix): `perSystem.crate2nix`
# calls the Cargo.nix with `crate2nix.config` and crate2nix's library.
# Evaluated without flake-parts: `perSystem` is a module of its own.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, lib ? pkgs.lib
, generatedCargoNix
}:
let
  perSystem = (import ../../nix/flake-module.nix { }).perSystem;
  evaluated = lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { crate2nix.cargoNix = generatedCargoNix; }
      # Two definitions merge as modules.
      { crate2nix.config.rootFeatures = [ "default" ]; }
      { crate2nix.config.rootFeatures = [ "extra" ]; }
    ];
  };
  cargoNix = evaluated.config.crate2nix.cargoNixResult;
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16";
cargoNix.rootCrate.build
