# See https://nix-community.github.io/crate2nix/10_getting_started/40_recommended_setup/,
# also for fenix instead of rust-overlay.
{
  description = "A Rust project built with crate2nix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    crate2nix.url = "github:nix-community/crate2nix";
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      imports = [ inputs.crate2nix.flakeModules.default ];

      perSystem =
        { system, pkgs, ... }:
        {
          crate2nix = {
            cargoNix = ./Cargo.nix;
            config = {
              toolchain = {
                file = ./rust-toolchain.toml;
                rustOverlay = inputs.rust-overlay;
              };
              # clippy needs crate2nix's buildRustCrate.
              buildRustCrateForPkgs = inputs.crate2nix.lib.buildRustCrateForPkgs;
              localCrates.checks.clippy.enable = true;
            };
            packages.enable = true;
            checks.enable = true;
            upToDateCheck.enable = true;
          };

          devShells.default = pkgs.mkShell {
            packages = [
              ((inputs.rust-overlay.lib.mkRustBin { } pkgs).fromRustupToolchainFile ./rust-toolchain.toml)
              inputs.crate2nix.packages.${system}.default
            ];
          };
        };
    };
}
