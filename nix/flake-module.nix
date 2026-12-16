# A flake-parts module for projects built with crate2nix, exported as
# `crate2nix.flakeModules.default`:
#
#   imports = [ inputs.crate2nix.flakeModules.default ];
#   perSystem = { config, pkgs, ... }: {
#     crate2nix = {
#       cargoNix = ./Cargo.nix;
#       config = { pkgs, ... }: {
#         baseConfig = "0.16";
#         crates.openssl-sys.buildInputs = [ pkgs.openssl ];
#       };
#     };
#     packages.default = config.crate2nix.cargoNixResult.rootCrate.build;
#     # Or let the module add the packages (off by default):
#     # crate2nix.packages.enable = true;
#     # And the checks of `Cargo.nix`, e.g. the tests with baseConfig "0.16":
#     # crate2nix.checks.enable = true;
#   };
#
# Experimental, see
# https://nix-community.github.io/crate2nix/30_building/36_crate2nix_config/
{ ... }:
{
  perSystem = { config, options, pkgs, lib, ... }:
    let
      cfg = config.crate2nix;
      inherit (lib) mkOption types;
    in
    {
      options.crate2nix = {
        cargoNix = mkOption {
          type = types.nullOr (types.either types.path types.package);
          default = null;
          description = ''
            The generated `Cargo.nix`: a path, or the result of
            `generatedCargoNix`.
          '';
        };
        config = mkOption {
          type = types.deferredModule;
          default = { };
          description = ''
            The `crate2nixConfig` module for `Cargo.nix`, merged with its
            `crate2nix-config.nix`. Several definitions merge as modules.
          '';
        };
        toolchain = mkOption {
          type = types.nullOr (types.functionTo types.raw);
          default = null;
          example = lib.literalExpression "p: p.rust-bin.stable.latest.default";
          description = ''
            The Rust toolchain to build the crates with: a function from a
            package set to the toolchain that runs on its host platform. It
            gets the right package set for cross-compilation, too. The crates
            are then built with crate2nix's `buildRustCrate`
            (`crate2nix.lib.buildRustCrateForPkgsWithToolchain`), unless
            `args.buildRustCrateForPkgs` is set. `null` leaves the builder to
            `config` and `args`: by default `pkgs.buildRustCrate`.
          '';
        };
        args = mkOption {
          type = types.attrsOf types.raw;
          default = { };
          description = ''
            Other arguments of `Cargo.nix`, e.g. `{ buildRustCrateForPkgs = ...; }`.
            Arguments passed here win over the same settings in `config`.
          '';
        };
        crate2nixLib = mkOption {
          type = types.nullOr types.raw;
          default = {
            cargoNixLib = import ../crate2nix/templates/nix/crate2nix/lib.nix;
          };
          defaultText = lib.literalExpression "crate2nix.lib";
          description = ''
            crate2nix's library, passed as `crate2nixLib` to a `Cargo.nix`
            that doesn't embed it (`crate2nix generate --no-embed-lib`): by
            default the one of this flake input, which must have the
            interface of the `Cargo.nix`. `null` leaves the file's own default, the library of
            the crate2nix that generated it, if that is in the store.
          '';
        };
        packages.enable = lib.mkEnableOption ''
          a package for each workspace member (`packages.<member>`), and
          `packages.default` for the root crate or, in a workspace without
          one, all members
        '';
        checks.enable = lib.mkEnableOption ''
          the checks of `Cargo.nix` (`cargoNix.checks`, `"<member>-<check>"`)
          as the flake's `checks`. Which checks exist is decided by
          `config` (`checks.<name>.enable`, e.g. by the base config "0.16")
        '';
        cargoNixResult = mkOption {
          type = types.raw;
          readOnly = true;
          description = ''
            `Cargo.nix` called with `config` and `args` (and crate2nix's
            library, for a `Cargo.nix` that doesn't embed it).
          '';
        };
      };

      # Defaults, so that the flake's own definitions win.
      config.packages =
        let
          cargoNix = cfg.cargoNixResult;
          # `allWorkspaceMembers.members` share the derivations of their
          # common crates (older Cargo.nix files don't have them).
          members = cargoNix.allWorkspaceMembers.members or (lib.mapAttrs (_: member: member.build) (cargoNix.workspaceMembers or { }));
        in
        lib.mkIf cfg.packages.enable (
          lib.mapAttrs (_: lib.mkDefault) (
            members
            // {
              default = if cargoNix ? rootCrate then cargoNix.rootCrate.build else cargoNix.allWorkspaceMembers;
            }
          )
        );

      config.checks = lib.mkIf cfg.checks.enable (
        lib.mapAttrs (_: lib.mkDefault) (cfg.cargoNixResult.checks or { })
      );

      config.crate2nix.cargoNixResult =
        let
          takes = lib.functionArgs (import cfg.cargoNix);
          # Only with definitions, so that a `Cargo.nix` without config
          # evaluates no modules.
          configIsSet = options.crate2nix.config.highestPrio or 1500 < 1500;
        in
        if cfg.cargoNix == null then
          throw "crate2nix: set `perSystem.crate2nix.cargoNix` to the generated Cargo.nix."
        else
          pkgs.callPackage cfg.cargoNix (
            lib.optionalAttrs (takes ? crate2nixLib && cfg.crate2nixLib != null) { inherit (cfg) crate2nixLib; }
            // lib.optionalAttrs configIsSet { crate2nixConfig = cfg.config; }
            // lib.optionalAttrs (cfg.toolchain != null) {
              buildRustCrateForPkgs = (import ./build-rust-crate { }).buildRustCrateForPkgsWithToolchain cfg.toolchain;
            }
            // cfg.args
          );
    };
}
