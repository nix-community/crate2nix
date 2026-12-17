{
  perSystem = { config, self', inputs', pkgs, lib, system, ... }:
    let nodejs = pkgs.nodejs_24; in {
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

      packages.docs = pkgs.callPackage ./site.nix { inherit nodejs; };

      # The option reference, generated from the option definitions, see
      # options.nix. Checked in, so that the docs of each release have it.
      packages.docs-options = pkgs.writeText "30_options.md" (import ./options.nix { inherit lib; });

      # The docs in the states that RELEASE.md goes through next, so that
      # problems don't only show up with the release.
      checks =
        let
          inherit (config.packages.docs) minor releases;
          nextMinor = "${lib.versions.major minor}.${toString (lib.toInt (lib.versions.minor minor) + 1)}";
        in
        {
          docs-options-up-to-date = pkgs.runCommand "docs-options-up-to-date" { } ''
            if ! diff -u ${./src/content/docs/90_reference/30_options.md} ${config.packages.docs-options}; then
              echo "docs/src/content/docs/90_reference/30_options.md is out of date: run docs/regenerate_options.sh" >&2
              exit 1
            fi
            touch $out
          '';
          docs-release = config.packages.docs.override { crateVersion = "${minor}.0"; };
          docs-after-release = config.packages.docs.override {
            crateVersion = "${nextMinor}.0-alpha.1";
            releases = [{ version = minor; docs = ./.; }] ++ releases;
          };
        };
    };
}
