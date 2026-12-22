{ self, inputs, lib, ... }:
let
  # Without uncommitted changes: the commit, from which a Cargo.nix that doesn't
  # embed crate2nix's library can fetch it (if it is published).
  sourceInfo = if self ? rev then { inherit (self) rev narHash; } else null;
in
{
  flake.overlays.default = final: prev: {
    crate2nix = prev.callPackage ./default.nix { inherit sourceInfo; };
  };

  perSystem =
    { pkgs
    , system
    , ...
    }@perSystem: {
      # imports = [
      #   inputs.pre-commit-hooks.flakeModule
      # ];

      config.devshells.default = {
        # devshell's language/c.nix sets LIBRARY_PATH to "-L$DEVSHELL_DIR/lib",
        # which is not a search path, so linking against libiconv fails on
        # macOS. language/rust.nix already sets LIBRARY_PATH correctly, so we
        # add the C compiler and libiconv ourselves instead.
        imports = [
          "${inputs.devshell}/extra/language/rust.nix"
        ];

        packages = with pkgs; [
          clang
          rust-analyzer
          clippy
          rustc
          rustfmt
        ] ++ lib.optional pkgs.stdenv.hostPlatform.isDarwin (lib.getLib pkgs.libiconv);

        commands = with pkgs; [
          { package = cargo; category = "rust"; }
        ];
      };

      config.pre-commit = {
        settings.settings.rust.cargoManifestPath = "crate2nix/Cargo.toml";
        settings.hooks = {
          # rust
          rustfmt.enable = true;
          # clippy.enable = true;
        };
      };

      config.packages.default = pkgs.callPackage ./default.nix { inherit sourceInfo; };
      config.packages.crate2nix-from-json = pkgs.callPackage ./default-json.nix { inherit sourceInfo; };
      config.checks =
        # The checks get their sources from the flake's inputs rather than from
        # `builtins.fetchTree` of flake.lock (the defaults of tests.nix and
        # nix/nix-test-runner): fetchTree downloads a GitHub input again even
        # when its store path is valid already.
        let
          # The nix-test binary that runs the unit tests is built with the stable
          # nixpkgs/crate2nix. The "unstable" build is tested in the tests.nix checks.
          nixTestRunner = import "${self}/nix/nix-test-runner" {
            inherit system;
            inherit (inputs) crate2nix_stable nixpkgs_stable;
            nixTestRunnerSrc = inputs.nix-test-runner;
          };
        in
        {
          unit-tests = pkgs.callPackage ./templates/nix/crate2nix/tests/run.nix {
            inherit nixTestRunner;
          };
          tools-unit-tests = pkgs.callPackage ../tools-tests/run.nix {
            inherit nixTestRunner;
          };
        } // import ../nix/flake-template-test.nix {
          inherit lib system;
          inherit (inputs) nixpkgs flake-parts;
          crate2nix = self;
        } // import ../nix/devshells-test.nix {
          inherit lib system;
          inherit (inputs) nixpkgs flake-parts devshell;
          crate2nix = self;
        } // (pkgs.callPackage ../tests.nix {
          inherit (inputs) nixpkgs;
          nixTestRunnerSrc = inputs.nix-test-runner;
        }).checks;
    };
}
