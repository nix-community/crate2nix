{
  # provider perSystem
  transposition.tools = { };

  perSystem = { config, pkgs, lib, ... }: {
    options.tools = lib.mkOption {
      description = ''
        Library functions to generate the `Cargo.nix` build
        file automatically.
      '';

      type = lib.types.submoduleWith {
        modules = [
          {
            options.generatedCargoNix = lib.mkOption {
              description = ''
                Returns a derivation containing the generated `Cargo.nix` file
                which can be called with `pkgs.callPackage`.

                name: will be part of the derivation name
                src: the source that is needed to build the crate, usually the
                crate/workspace root directory
                cargoToml: Path to the Cargo.toml file relative to src, "Cargo.toml" by
                default.
                manifestsOnly: generate `Cargo.nix` from the manifests only, so
                that editing a source file doesn't generate it again. `Cargo.nix`
                then needs a `crate2nixConfig` module with
                `localCratesSrc = path: src + path`.
              '';
              type = lib.types.functionTo lib.types.package;
            };
            options.cargoNixUpToDate = lib.mkOption {
              description = ''
                Returns a check that a checked-in `Cargo.nix` is up to date.

                src: the root of the repository
                cargoNix: the path of `Cargo.nix` relative to src, "Cargo.nix"
                by default
                cargo: the one that you generate `Cargo.nix` with, by default
                that of nixpkgs
                crate2nix: the same, by default this flake's package
              '';
              type = lib.types.functionTo lib.types.package;
            };
            options.appliedCargoNix = lib.mkOption {
              description = ''
                Applies the default arguments from pkgs to the generated `Cargo.nix` file.
                
                name: will be part of the derivation name
                src: the source that is needed to build the crate, usually the crate/workspace root directory
                cargoToml: Path to the Cargo.toml file relative to src, "Cargo.toml" by default.
                manifestsOnly: see generatedCargoNix; sets `localCratesSrc`.
                Other arguments (rootFeatures, buildRustCrateForPkgs,
                crate2nixConfig, ...): passed on to `Cargo.nix` unless null.
              '';
              type = lib.types.functionTo lib.types.attrs;
            };
            options.defaultLocalCratesFileset = lib.mkOption {
              description = ''
                The files of a local crate that are part of its source by
                default, as a `lib.fileset`. Takes the same attribute set as
                the `localCratesFileset` option of `crate2nixConfig`.
              '';
              type = lib.types.functionTo lib.types.raw;
            };
            options.buildRustCrateForPkgs = lib.mkOption {
              description = ''
                crate2nix's variant of nixpkgs' `buildRustCrate`:
                `buildRustCrateForPkgs pkgs` is a drop-in replacement for
                `pkgs.buildRustCrate`. Pass it as `buildRustCrateForPkgs` to a
                `Cargo.nix` or to `appliedCargoNix` to opt in. The base
                config "0.16" uses it for a `Cargo.nix` without embedded library.
              '';
              type = lib.types.functionTo lib.types.raw;
            };
          }
        ];
      };
    };

    config.tools =
      let tools = pkgs.callPackage ../../tools.nix { };
      in {
        inherit (tools) generatedCargoNix appliedCargoNix defaultLocalCratesFileset
          buildRustCrateForPkgs;
        # With the crate2nix that users of the flake run.
        cargoNixUpToDate = args: tools.cargoNixUpToDate ({ crate2nix = config.packages.default; } // args);
      };

    config.checks = {
      toolsGeneratedCargoNix_crate2nix =
        let
          cargoNixBuilder = config.tools.generatedCargoNix { name = "crate2nix"; src = ../../crate2nix; };
          cargoNix = pkgs.callPackage cargoNixBuilder { };
        in
        cargoNix.rootCrate.build;

      # appliedCargoNix uses nixpkgs' buildRustCrate by default.
      toolsAppliedCargoNix_crate2nix =
        let
          cargoNix = config.tools.appliedCargoNix { name = "crate2nix"; src = ../../crate2nix; };
          build = cargoNix.rootCrate.build;
        in
        assert lib.assertMsg (!(build ? crate2nix))
          "appliedCargoNix uses crate2nix's buildRustCrate by default";
        build;

      # Opting in to crate2nix's buildRustCrate.
      toolsAppliedCargoNix_crate2nix_crate2nixBuildRustCrate =
        let
          cargoNix = config.tools.appliedCargoNix {
            name = "crate2nix";
            src = ../../crate2nix;
            inherit (config.tools) buildRustCrateForPkgs;
          };
          build = cargoNix.rootCrate.build;
        in
        assert lib.assertMsg ((build.crate2nix.builder or null) == "crate2nix")
          "appliedCargoNix ignores buildRustCrateForPkgs";
        build;
    };
  };
}
