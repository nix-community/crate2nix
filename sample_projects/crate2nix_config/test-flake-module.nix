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
        options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; };
      }
      module
      { crate2nix.cargoNix = generatedCargoNix; }
      # Two definitions merge as modules.
      { crate2nix.config.rootFeatures = [ "default" ]; }
      { crate2nix.config.rootFeatures = [ "extra" ]; }
    ];
  };
  evaluated = evaluateWith { };
  # Packages and checks are off by default.
  enabled = evaluateWith {
    crate2nix.packages.enable = true;
    crate2nix.checks.enable = true;
  };
  cargoNix = evaluated.config.crate2nix.cargoNixResult;
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16";
assert evaluated.config.packages == { } && evaluated.config.checks == { };
assert builtins.attrNames enabled.config.packages == [ "crate2nix_config" "default" ];
assert builtins.attrNames enabled.config.checks == [ "crate2nix_config-tests" ];
assert enabled.config.packages.default.drvPath == cargoNix.rootCrate.build.drvPath;
cargoNix.rootCrate.build
