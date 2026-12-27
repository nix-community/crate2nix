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
#     # And the crates' inputs to a shell of devshell's flake-parts module:
#     # crate2nix.addToDevshells = [ "default" ];
#   };
#
# See
# https://nix-community.github.io/crate2nix/30_building/20_crate2nix_config/
#
# The option reference of the docs is generated from the options here: after
# changing them, run docs/regenerate_options.sh.
{ self ? null, ... }:
{
  perSystem = { config, options, pkgs, lib, ... }:
    let
      cfg = config.crate2nix;
      # Without `Cargo.nix`, the flake has no packages and checks of it, but
      # e.g. a dev shell with crate2nix to generate it.
      cargoNixExists = lib.warnIf missing
        "crate2nix: ${toString cfg.cargoNix} doesn't exist (or git doesn't track it), so its packages and checks, and what it adds to dev shells, are missing. Run `crate2nix generate` and `git add` the file."
        (!missing);
      missing = builtins.isPath cfg.cargoNix && !builtins.pathExists cfg.cargoNix;
      inherit (lib) mkOption types;
    in
    {
      imports = [ (import ./devshells.nix { inherit cargoNixExists; }) ];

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
            interface of the `Cargo.nix`. `null` leaves the file's own
            default, the library of the crate2nix that generated it, if that
            is in the store.
          '';
        };
        packages.enable = lib.mkEnableOption ''
          a package for each workspace member (`packages.<member>`), and
          `packages.default` for the root crate or, in a workspace without
          one, all members. With crate2nix's buildRustCrate, also
          `packages."<member>-examples"` (`examplesBuild`) for each member
          with examples, `packages."<member>-benches"` (`benchesBuild`)
          for each member with benchmarks, and `packages."<member>-doc"`
          (`docWithDependencies`: the API docs of the member and of its
          dependencies, like `cargo doc`) for each member with a library or
          binary to document, and `packages.doc` (`allWorkspaceMembersDoc`:
          the API docs of all members and their dependencies in one tree,
          like `cargo doc --workspace`) if any member has docs, also in a
          workspace with a single member. A member with the name of one of
          these packages keeps its own
        '';
        checks.enable = lib.mkEnableOption ''
          the checks of `Cargo.nix` (`cargoNix.checks`, `"<member>-<check>"`,
          `"<member>-test-<kind>-<target>"` for `checks.testTargets`,
          `"<member>-test-group-<group>"` and
          `"<member>-test-groups-disjoint"` for `checks.testGroups`)
          as the flake's `checks`. Which checks exist is decided by
          `config` (`checks.<name>.enable`, e.g. by the base config "0.16")
        '';
        addToDevshells = mkOption {
          type = types.listOf types.str;
          default = [ ];
          example = [ "default" ];
          description = ''
            The names of the shells of [devshell's flake-parts
            module](https://flake.parts/options/devshell.html)
            (`devshells.<name>`) to which to add what the workspace needs for
            development: the packages and environment variables of
            `allWorkspaceMembersDevInputs`, see
            https://nix-community.github.io/crate2nix/30_building/60_dev_shell/.
            They merge with your settings of the shell, which win. Import
            `inputs.devshell.flakeModule`, too.
          '';
        };
        upToDateCheck = {
          enable = lib.mkEnableOption ''
            the check `cargo-nix-up-to-date`, which fails if the checked-in
            `cargoNix` isn't what `crate2nix generate` generates now
          '';
          src = mkOption {
            type = types.path;
            default = /. + builtins.unsafeDiscardStringContext (toString self.sourceInfo);
            defaultText = lib.literalMD "the root of the flake's repository";
            description = "The root of the repository with `cargoNix`.";
          };
          cargo = mkOption {
            type = types.package;
            default =
              let
                # A `Cargo.nix` of an older crate2nix has no config.
                hasConfig = lib.functionArgs (import cfg.cargoNix) ? crate2nixConfig;
                toolchain = (import ../crate2nix/templates/nix/crate2nix/config.nix { inherit lib; }).toolchainFunction
                  cfg.cargoNixResult.crate2nixConfig.toolchain;
              in
              if !hasConfig || toolchain == null then pkgs.cargo else toolchain pkgs.pkgsBuildHost;
            defaultText = lib.literalMD "that of `config.toolchain`, else `pkgs.cargo`";
            description = "The cargo to generate with: use the one of your dev shell.";
          };
          crate2nix = mkOption {
            type = types.package;
            default = (import ../tools.nix { inherit pkgs; }).internal.crate2nix;
            defaultText = lib.literalMD "that of this flake input";
            description = "The crate2nix to generate with: use the one of your dev shell.";
          };
        };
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
          # `"<member>-examples"`, `"<member>-benches"` and `"<member>-doc"`:
          # only for the members that have any (as Cargo.nix records them),
          # and only with crate2nix's buildRustCrate, which can build them
          # (and with a Cargo.nix of a crate2nix that has them), so that the
          # flake's packages evaluate.
          builtWith = name: feature:
            let marker = members.${name}.crate2nix or { };
            in (marker.builder or null) == "crate2nix"
              && builtins.elem feature (marker.features or [ ]);
          # The members whose docs crate2nix's buildRustCrate can build:
          # with a library or a binary without `doc = false`.
          documentedMembers = lib.filterAttrs
            (name: member:
              let crate = cargoNix.internal.crates.${member.packageId} or { };
              in
              member ? docWithDependencies && builtWith name "rustdoc"
              && ((crate.hasLib or true) && (crate.libDoc or true)
              || builtins.any (bin: bin.doc or true) (crate.crateBin or [ ])))
            (cargoNix.workspaceMembers or { });
          allTargetPackages = lib.concatMapAttrs
            (name: member:
              let
                crate = cargoNix.internal.crates.${member.packageId} or { };
                supported = member ? examplesBuild && builtWith name "examplesBenches";
              in
              lib.optionalAttrs (supported && crate.examples or [ ] != [ ]) { "${name}-examples" = member.examplesBuild; }
                // lib.optionalAttrs (supported && crate.benches or [ ] != [ ]) { "${name}-benches" = member.benchesBuild; }
                # `docWithDependencies`, like `cargo doc`: the docs that one
                # browses, in which the types of the dependencies are links
                # and which the search covers.
                // lib.optionalAttrs (documentedMembers ? ${name}) {
                "${name}-doc" = member.docWithDependencies;
              })
            (cargoNix.workspaceMembers or { })
          # `doc`: the docs of the whole workspace in one tree, like `cargo
          # doc --workspace`, if any member has docs, also for a single
          # member (where it is that member's docs, too).
          // lib.optionalAttrs (cargoNix ? allWorkspaceMembersDoc && documentedMembers != { }) {
            doc = cargoNix.allWorkspaceMembersDoc;
          };
          # A member named like one of them (e.g. `foo-examples` or `foo-doc`
          # next to `foo`, or `doc`) keeps its package; the generated one is
          # left out.
          targetPackages = removeAttrs allTargetPackages (builtins.attrNames members);
        in
        lib.mkIf (cfg.packages.enable && cargoNixExists) (
          lib.mapAttrs (_: lib.mkDefault) (
            members
            // targetPackages
            // {
              default = if cargoNix ? rootCrate then cargoNix.rootCrate.build else cargoNix.allWorkspaceMembers;
            }
          )
        );

      config.checks = lib.mkMerge [
        (lib.mkIf (cfg.checks.enable && cargoNixExists) (
          lib.mapAttrs (_: lib.mkDefault) (cfg.cargoNixResult.checks or { })
        ))
        (lib.mkIf (cfg.upToDateCheck.enable && cargoNixExists) {
          cargo-nix-up-to-date = (import ../tools.nix { inherit pkgs; }).cargoNixUpToDate {
            inherit (cfg.upToDateCheck) src cargo crate2nix;
            cargoNix =
              let
                root = "${toString cfg.upToDateCheck.src}/";
                file = builtins.unsafeDiscardStringContext (toString cfg.cargoNix);
              in
              if lib.hasPrefix root file
              then lib.removePrefix root file
              else throw "crate2nix: upToDateCheck needs a `cargoNix` that is a file in `upToDateCheck.src`.";
          };
        })
      ];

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
            // cfg.args
          );
    };
}
