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

      # All versions, each in its directory, e.g. 0.15/. The URLs without a
      # version (which generated `Cargo.nix` files link to) redirect to the
      # latest release, or to the newest version that has the page.
      packages.docs =
        let
          crateVersion = (builtins.fromTOML (builtins.readFile ../crate2nix/Cargo.toml)).package.version;
          releases = import ./releases.nix;

          current = {
            version = lib.versions.majorMinor crateVersion;
            unreleased = lib.hasInfix "-" crateVersion;
            src = null;
          };

          sources =
            if lib.any (release: release.version == current.version) releases then
              throw ''
                docs/releases.nix lists ${current.version}, but crate2nix/Cargo.toml still has the version ${crateVersion}.
                After a release, bump it to the next alpha version, see RELEASE.md.
              ''
            else
              [ current ] ++ map
                (release: {
                  inherit (release) version;
                  unreleased = false;
                  src = pkgs.fetchFromGitHub {
                    owner = "nix-community";
                    repo = "crate2nix";
                    inherit (release) rev hash;
                  };
                })
                releases;

          latest = (lib.findFirst (v: !v.unreleased) current sources).version;

          versions = map
            (v: {
              inherit (v) version unreleased;
              latest = v.version == latest;
            })
            sources;

          site = { version, src, ... }: pkgs.buildNpmPackage {
            pname = "docs";
            inherit version;

            inherit nodejs;

            src =
              pkgs.nix-gitignore.gitignoreSource [
                ".vscode"
                "README.md"
                ".gitignore"
                "nix"
                "*.nix"
              ]
                ./.;

            # The links in the docs have no version.
            postPatch = lib.optionalString (src != null) ''
              rm -r src/content/docs
              cp -r --no-preserve=mode ${src}/docs/src/content/docs src/content/docs
            '' + ''
              find src/content/docs -name '*.md*' -exec \
                sed -i -E 's#(\]\(|href=")/crate2nix/#\1/crate2nix/${version}/#g' {} +
            '';

            env = {
              DOCS_VERSION = version;
              DOCS_VERSIONS = builtins.toJSON versions;
              DOCS_IS_RELEASE = if src != null then "1" else "0";

              # Make sharp use its prebuilt libvips from the npm cache, never a system one.
              SHARP_IGNORE_GLOBAL_LIBVIPS = "1";
            };

            installPhase = ''
              runHook preInstall
              cp -pr --reflink=auto dist $out/
              runHook postInstall
            '';

            npmDepsHash = "sha256-S3iUQUOmX0Od5Ii5PH2ooz5wwBID8x1R7xYFO16Q0h4=";
          };

          # Newest first, but the latest release before all others.
          redirectOrder = [ latest ] ++ lib.remove latest (map (v: v.version) versions);
        in
        pkgs.runCommand "crate2nix-docs" { } ''
          mkdir $out
          ${lib.concatMapStrings (v: ''
            cp -r --no-preserve=mode ${site v} $out/${v.version}
          '') sources}

          # GitHub Pages only uses the 404 page at the root.
          cp $out/${latest}/404.html $out/404.html

          for version in ${toString redirectOrder}; do
            (cd $out/$version && find . -name index.html -printf '%P\n') | while read -r page; do
              test ! -e "$out/$page" || continue
              mkdir -p "$(dirname "$out/$page")"
              url="/crate2nix/$version/''${page%index.html}"
              cat > "$out/$page" <<EOF
          <!doctype html>
          <meta charset="utf-8">
          <title>crate2nix docs</title>
          <link rel="canonical" href="https://nix-community.github.io$url">
          <script>location.replace("$url" + location.hash)</script>
          <noscript><meta http-equiv="refresh" content="0; url=$url"></noscript>
          <a href="$url">$url</a>
          EOF
            done
          done

          # Every link to another page must stay in its version and exist.
          (cd $out && grep -rnoE --include=index.html '(href|src)="/crate2nix/[^"#?]*' .) > links
          broken=
          while IFS= read -r match; do
            file=''${match%%:*}
            target=''${match#*\"/crate2nix/}
            version=''${file#./}
            version=''${version%%/*}
            case $file in ./[0-9]*.[0-9]*/*) ;; *) continue ;; esac
            # The banner links to the latest release.
            if test "$target" != "${latest}/"; then
              case $target in "$version"/*) ;; *) echo "other version: $match"; broken=1 ;; esac
            fi
            test -e "$out/$target" || { echo "broken link: $match"; broken=1; }
          done < links
          test -z "$broken"
        '';
    };
}
