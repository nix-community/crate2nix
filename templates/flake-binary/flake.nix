{
  description = "Rust-Nix";

  inputs = {
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    rust-overlay.url = "github:oxalica/rust-overlay";
    crate2nix.url = "github:nix-community/crate2nix";

    # Development

    devshell = {
      url = "github:numtide/devshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  nixConfig = {
    extra-trusted-public-keys = "eigenvalue.cachix.org-1:ykerQDDa55PGxU25CETy9wF6uVDpadGGXYrFNJA3TUs=";
    extra-substituters = "https://eigenvalue.cachix.org";
    allow-import-from-derivation = true;
  };

  outputs =
    inputs @ { self
    , nixpkgs
    , flake-parts
    , rust-overlay
    , crate2nix
    , ...
    }: flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      imports = [
        ./nix/rust-overlay/flake-module.nix
        ./nix/devshell/flake-module.nix
      ];

      perSystem = { system, pkgs, lib, inputs', ... }:
        let
          # If you dislike IFD, you can also generate it with `crate2nix generate`
          # on each dependency change and use `./Cargo.nix` instead of
          # `generatedCargoNix` below.
          generatedCargoNix = inputs.crate2nix.tools.${system}.generatedCargoNix {
            name = "rustnix";
            src = ./.;
            # For `cargo metadata`.
            cargo = pkgs.pkgsBuildHost.rust-toolchain;
          };

          # Not `appliedCargoNix`: it uses the nixpkgs of crate2nix, without
          # our rust-toolchain.
          cargoNix = pkgs.callPackage generatedCargoNix {
            # Build all crates with our rust-toolchain. crate2nix calls this
            # with different package sets, so always use the `pkgs` argument.
            # `pkgsBuildHost` has the toolchain that runs on the build machine,
            # also if you cross-compile.
            buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate.override {
              rustc = pkgs.pkgsBuildHost.rust-toolchain;
              cargo = pkgs.pkgsBuildHost.rust-toolchain;
            };
          };
        in
        rec {
          checks = {
            rustnix = cargoNix.rootCrate.build.override {
              runTests = true;
            };
          };

          packages = {
            rustnix = cargoNix.rootCrate.build;
            default = packages.rustnix;

            inherit (pkgs) rust-toolchain;

            rust-toolchain-versions = pkgs.writeShellScriptBin "rust-toolchain-versions" ''
              ${pkgs.rust-toolchain}/bin/cargo --version
              ${pkgs.rust-toolchain}/bin/rustc --version
            '';
          };
        };
    };
}
