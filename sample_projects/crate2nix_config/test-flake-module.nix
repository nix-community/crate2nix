# crate2nix's flake-parts module (nix/flake-module.nix): `perSystem.crate2nix`
# calls the Cargo.nix with `crate2nix.config` and crate2nix's library.
# Evaluated without flake-parts: `perSystem` is a module of its own.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, lib ? pkgs.lib
, generatedCargoNix
}:
let
  perSystem = (import ../../nix/flake-module.nix { }).perSystem;
  evaluateWith = module: lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      # Declared by flake-parts.
      {
        options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; };
      }
      module
      { crate2nix.cargoNix = generatedCargoNix; }
      # Two definitions merge as modules.
      { crate2nix.config.rootFeatures = [ "default" ]; }
      { crate2nix.config.rootFeatures = [ "extra" ]; }
    ];
  };
  evaluated = evaluateWith { };
  # Packages are off by default.
  enabled = evaluateWith {
    crate2nix.packages.enable = true;
  };
  cargoNix = evaluated.config.crate2nix.cargoNixResult;
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16";
assert evaluated.config.packages == { };
assert builtins.attrNames enabled.config.packages == [ "crate2nix_config" "default" ];
assert enabled.config.packages.default.drvPath == cargoNix.rootCrate.build.drvPath;
cargoNix.rootCrate.build
