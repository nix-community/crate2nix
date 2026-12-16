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
      { crate2nix.config.baseConfig = "0.16"; }
    ];
  };
  evaluated = evaluateWith { };
  # Packages are off by default.
  enabled = evaluateWith {
    crate2nix.packages.enable = true;
  };
  cargoNix = evaluated.config.crate2nix.cargoNixResult;
  # Without `crate2nix.config`, no crate2nixConfig is passed: only
  # crate2nix-config.nix applies.
  withoutConfig = (lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { crate2nix.cargoNix = generatedCargoNix; }
    ];
  }).config.crate2nix.cargoNixResult;
  # The checks of Cargo.nix, off by default: the base config "0.16" enables
  # the tests of the members.
  withChecks = evaluateWith {
    crate2nix.checks.enable = true;
  };
  # The flake's own packages win over the module's.
  overridden = evaluateWith {
    crate2nix.packages.enable = true;
    packages.default = pkgs.hello;
  };
  # `toolchain` of the config builds the crates, here with nixpkgs' rustc in
  # another derivation.
  toolchain = p: p.symlinkJoin {
    name = "test-toolchain";
    paths = [ p.rustc p.cargo ];
  };
  withToolchain = (evaluateWith {
    crate2nix.config.toolchain.package = toolchain;
  }).config.crate2nix.cargoNixResult.rootCrate.build;
  # Before `crate2nix generate`: no packages and checks, but the rest of the
  # flake evaluates.
  withoutFile = (lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      {
        crate2nix = {
          cargoNix = ./no-such-Cargo.nix;
          packages.enable = true;
          checks.enable = true;
        };
      }
    ];
  }).config;
  # The check generates with the cargo of `toolchain`, also for a `Cargo.nix`
  # of an older crate2nix without `crate2nixConfig`.
  upToDateCheck = module: (lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { crate2nix.upToDateCheck = { enable = true; src = ../..; }; }
      { crate2nix.config.toolchain.package = toolchain; }
      module
    ];
  }).config.checks.cargo-nix-up-to-date.nativeBuildInputs;
in
assert builtins.elem (toolchain pkgs.pkgsBuildHost)
  (upToDateCheck { crate2nix.cargoNix = ../codegen/Cargo.nix; });
assert builtins.elem pkgs.cargo
  (upToDateCheck { crate2nix.cargoNix = ./old-Cargo.nix; });
assert withoutFile.packages == { } && withoutFile.checks == { };
assert builtins.elem (toolchain pkgs.pkgsBuildHost) withToolchain.nativeBuildInputs;
assert withoutConfig.crate2nixConfig.baseConfig == null;
assert withoutConfig.crate2nixConfig.rootFeatures == [ "default" ];
assert overridden.config.packages.default == pkgs.hello;
assert cargoNix.crate2nixConfig.baseConfig == "0.16";
assert evaluated.config.packages == { };
assert evaluated.config.checks == { };
assert builtins.attrNames withChecks.config.checks == [ "crate2nix_config-tests" ];
assert withChecks.config.checks.crate2nix_config-tests.drvPath == cargoNix.workspaceMembers.crate2nix_config.checks.tests.drvPath;
assert builtins.attrNames enabled.config.packages == [ "crate2nix_config" "default" ];
assert enabled.config.packages.default.drvPath == cargoNix.rootCrate.build.drvPath;
cargoNix.rootCrate.build
