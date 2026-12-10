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
#     # Or let the module add packages and checks (off by default):
#     # crate2nix.packages.enable = true;
#     # crate2nix.checks.enable = true;
#   };
#
# Status: prototype, see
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
        args = mkOption {
          type = types.attrsOf types.raw;
          default = { };
          description = ''
            Other arguments of `Cargo.nix`, e.g. `{ buildRustCrateForPkgs = ...; }`.
            Arguments passed here win over the same settings in `config`.
          '';
        };
        packages.enable = lib.mkEnableOption ''
          a package for each workspace member (`packages.<member>`), and
          `packages.default` for the root crate or, in a workspace without
          one, all members
        '';
        checks.enable = lib.mkEnableOption ''
          the tests of each workspace member as a check
          (`checks."<member>-tests"`): the member's `checks` of `Cargo.nix`
          where it has them, otherwise its build with `runTests = true`
        '';
        cargoNixResult = mkOption {
          type = types.raw;
          readOnly = true;
          description = ''
            `Cargo.nix` called with `config` and `args` (and crate2nix's
            library, for a `Cargo.nix` generated with a base config).
          '';
        };
      };

      config.packages =
        let
          cargoNix = cfg.cargoNixResult;
          members = lib.mapAttrs (_: member: member.build) (cargoNix.workspaceMembers or { });
        in
        lib.mkIf cfg.packages.enable (
          members
          // {
            default = if cargoNix ? rootCrate then cargoNix.rootCrate.build else cargoNix.allWorkspaceMembers;
          }
        );

      config.checks = lib.mkIf cfg.checks.enable (
        lib.concatMapAttrs
          (name: member: {
            "${name}-tests" = member.checks.tests or (member.build.override { runTests = true; });
          })
          (cfg.cargoNixResult.workspaceMembers or { })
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
            lib.optionalAttrs (takes ? crate2nixLib)
              {
                crate2nixLib.crate2nixConfigLib = import ../crate2nix/templates/nix/crate2nix/config.nix;
              }
            // lib.optionalAttrs configIsSet { crate2nixConfig = cfg.config; }
            // cfg.args
          );
    };
}
