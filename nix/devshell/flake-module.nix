{ inputs
, ...
}: {
  imports = [
    inputs.devshell.flakeModule
  ];
  config.perSystem =
    { config
    , system
    , inputs'
    , lib
    , pkgs
    , ...
    } @ perSystem: {
      devshells.default = {
        packages = with pkgs; [
          nil

          jq
          niv
          coreutils
          gnugrep
          util-linux
          cacert
        ];

        commands = with pkgs; [
          { package = gitMinimal; }
          { package = prek; }
          { package = nixpkgs-fmt; category = "nix"; }
          { package = nixfmt; category = "nix"; }
          { package = nix; category = "nix"; }
          { package = nix-prefetch-git; category = "nix"; }
          {
            inherit (callPackage ../nix-test-runner {
              inherit (inputs) crate2nix_stable nixpkgs_stable;
              nixTestRunnerSrc = inputs.nix-test-runner;
            }) package;
            name = "nix-test";
            category = "nix";
            help = "nix test runner for unit tests.";
          }
          { package = inputs'.cachix.packages.default; category = "nix"; }
        ];

        env = [
          {
            name = "IN_CRATE2NIX_SHELL";
            value = "1";
          }
          {
            name = "NIX_PATH";
            value = "nixpkgs=${inputs.nixpkgs}";
          }
        ];

        # Not git-hooks.nix's installationScript: see install-hooks.nix.
        devshell.startup.pre-commit.text =
          let
            installHooks = pkgs.callPackage ../pre-commit/install-hooks.nix {
              inherit (perSystem.config.pre-commit.settings) configFile configPath;
              prek = perSystem.config.pre-commit.settings.package;
            };
          in
          ''
            ${lib.getExe installHooks}
          '';
      };
    };
}
