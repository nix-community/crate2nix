{
  description = ''
    crate2nix generates [nix](https://nixos.org/nix/) build files for [rust](https://www.rust-lang.org/)
    crates using [cargo](https://crates.io/).
  '';

  nixConfig = {
    extra-trusted-public-keys = "eigenvalue.cachix.org-1:ykerQDDa55PGxU25CETy9wF6uVDpadGGXYrFNJA3TUs=";
    extra-substituters = "https://eigenvalue.cachix.org";
    allow-import-from-derivation = true;
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    flake-compat.url = "https://flakehub.com/f/edolstra/flake-compat/1.tar.gz";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    # Development

    devshell = {
      url = "github:numtide/devshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-test-runner = {
      url = "github:stoeffel/nix-test-runner";
      flake = false;
    };

    # The last stable crate2nix release and the latest stable NixOS release
    # build the test runner (nix/nix-test-runner), so that it works even if
    # the current branch has broken stuff. Not flakes, so that their own
    # inputs do not bloat the dependency graph
    # (https://github.com/nix-community/crate2nix/issues/371).
    # nixpkgs_stable is independent of crate2nix_stable's own nixpkgs: bump
    # it to each new NixOS release, and crate2nix_stable to each new
    # crate2nix release.
    crate2nix_stable = {
      url = "github:nix-community/crate2nix/7c33e664668faecf7655fa53861d7a80c9e464a2"; # 0.15.0
      flake = false;
    };
    nixpkgs_stable = {
      url = "github:NixOS/nixpkgs/nixos-26.11";
      flake = false;
    };

    cachix = {
      url = "github:cachix/cachix/latest";
      # we only want the binary, so we don't do this
      # inputs.nixpkgs.follows = "nixpkgs";
      inputs.devenv.follows = "";
      inputs.flake-compat.follows = "";
    };

    pre-commit-hooks = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-compat.follows = "flake-compat";
    };
  };

  outputs = inputs@{ nixpkgs, self, flake-parts, devshell, pre-commit-hooks, ... }: flake-parts.lib.mkFlake { inherit inputs; } {
    systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];

    imports = [
      ./nix/devshell/flake-module.nix
      ./nix/pre-commit/flake-module.nix
      ./nix/perSystem-tools/flake-module.nix
      ./crate2nix/flake-module.nix
      ./docs/flake-module.nix
    ];

    flake = { lib, ... }: {
      config.templates = rec {
        default = flake-binary;
        flake-binary = {
          path = ./templates/flake-binary;
          description = "A Rust project or workspace, built with crate2nix";
          welcomeText = ''
            In an existing project, your files are kept (Nix calls them
            conflicts). Delete the stub `src/main.rs` if you had none. If you had
            no `Cargo.lock`, run `nix develop -c cargo generate-lockfile` after
            `git add .`: the one of the template is for the stub.

            Add the files to git, generate `Cargo.nix`, and build:

                git init    # if it is no git repository yet
                git add .
                nix develop -c crate2nix generate
                git add Cargo.nix
                nix build
                nix flake check

            Generate `Cargo.nix` again whenever `Cargo.lock` or a `Cargo.toml`
            changes. See
            <https://nix-community.github.io/crate2nix/10_getting_started/10_recommended_setup/>.
          '';
        };
      };

      config.lib = {
        tools = import ./tools.nix;
        inherit (import ./nix/build-rust-crate { }) buildRustCrateForPkgs;
        cargoNixLib = import ./crate2nix/templates/nix/crate2nix/lib.nix;
        crate2nixConfigLib = import ./crate2nix/templates/nix/crate2nix/config.nix;
      };

      # A flake-parts module for projects: `perSystem.crate2nix`.
      config.flakeModules.default = {
        key = "crate2nix.flakeModules.default";
        imports = [ ./nix/flake-module.nix ];
        # The same as in a dev shell with `crate2nix.packages`.
        # (A value that depends on `system`, not a definition that does, with
        # which flake-parts can't tell whether there is a formatter.)
        perSystem = { system, pkgs, lib, ... }: {
          crate2nix.upToDateCheck.crate2nix = lib.mkDefault (
            self.packages.${system}.default or (import ./tools.nix { inherit pkgs; }).internal.crate2nix
          );
        };
      };

      options.lib = lib.mkOption {
        description = ''
          nix libraries exported by crate2nix.
        '';

        type = lib.types.submoduleWith {
          modules = [
            {
              options.tools = lib.mkOption {
                description = ''
                  Prefer the perSystem "tools" option which has the libary
                  already applied for the correct system.

                  Export the crate2nix/tools.nix function as property.

                  To use it, call it with pkgs.callPackage.
                '';

                type = lib.types.functionTo lib.types.attrs;
              };
              options.cargoNixLib = lib.mkOption {
                description = ''
                  crate2nix's Nix library, which `Cargo.nix` embeds by
                  default. A `Cargo.nix` generated with `crate2nix generate
                  --no-embed-lib` takes it as `crate2nixLib.cargoNixLib`:
                  pass `crate2nixLib = crate2nix.lib;`.
                '';
                type = lib.types.raw;
              };
              options.crate2nixConfigLib = lib.mkOption {
                description = ''
                  The `crate2nixConfig` library (`{ lib }: { ... }`), also
                  part of `cargoNixLib`.
                '';
                type = lib.types.raw;
              };
              options.buildRustCrateForPkgs = lib.mkOption {
                description = ''
                  crate2nix's variant of nixpkgs' `buildRustCrate`:
                  `buildRustCrateForPkgs pkgs` is a drop-in replacement for
                  `pkgs.buildRustCrate`. Pass it as `buildRustCrateForPkgs`
                  to a `Cargo.nix`. Same as the perSystem
                  `tools.buildRustCrateForPkgs`.
                '';
                type = lib.types.functionTo lib.types.raw;
              };
            }
          ];
        };
      };
    };

    perSystem = { config, pkgs, ... }: {
      formatter = pkgs.nixpkgs-fmt;
      checks = config.packages;
    };
  };
}
