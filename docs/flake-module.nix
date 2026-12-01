{
  perSystem = { config, self', inputs', pkgs, lib, system, ... }:
    let nodejs = pkgs.nodejs_22; in {
      devshells.default = {
        commands = [
          { package = nodejs; category = "docs"; }
          { package = pkgs.markdownlint-cli; category = "docs"; }
        ];
      };

      # https://github.com/cachix/pre-commit-hooks.nix/tree/master
      pre-commit = {
        settings = {
          hooks = {
            markdownlint = {
              enable = true;
              # https://github.com/DavidAnson/markdownlint/blob/main/schema/.markdownlint.jsonc
              settings.configuration = {
                # MD013/line-length : Line length : https://github.com/DavidAnson/markdownlint/blob/v0.32.1/doc/md013.md
                "MD013" = {
                  "line_length" = 120;
                  "code_block_line_length" = 120;
                  "tables" = false;
                };

                # MD024/no-duplicate-heading : Multiple headings with the same content : https://github.com/DavidAnson/markdownlint/blob/v0.32.1/doc/md024.md
                "MD024" = {
                  # we have multiple Bugfixes/Upgrading headings in the CHANGELOG for consistency.
                  "siblings_only" = true;
                };

                "MD033" = {
                  "allowed_elements" = [ "Card" ];
                };
              };
            };
          };
        };
      };

      packages.docs = pkgs.buildNpmPackage {
        pname = "docs";
        version = "0.1.0";

        inherit nodejs;

        src =
          pkgs.nix-gitignore.gitignoreSource [
            ".vscode"
            "README.md"
            ".gitignore"
            "nix"
            "flake.*"
          ]
            ./.;

        # Make sharp use its prebuilt binaries from the npm cache and never try
        # to compile against a system libvips (that would need node-addon-api).
        env.SHARP_IGNORE_GLOBAL_LIBVIPS = "1";

        installPhase = ''
          runHook preInstall
          cp -pr --reflink=auto dist $out/
          runHook postInstall
        '';

        npmDepsHash = "sha256-GrkPRhYsz2ip9pV0OBhH4xpp//QFAf/1Sbjif6gSnUU=";
      };
    };
}
