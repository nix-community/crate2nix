# The docs of all versions, each in its directory, e.g. 0.15/. The URLs without
# a version (which generated `Cargo.nix` files link to) redirect to the latest
# release, or to the newest version that has the page.
{ lib
, buildNpmPackage
, fetchFromGitHub
, fetchNpmDeps
, nix-gitignore
, nodejs
, python3
, runCommand
, crateVersion ? (builtins.fromTOML (builtins.readFile ../crate2nix/Cargo.toml)).package.version
, releases ? import ./releases.nix
}:
let
  minor = lib.versions.majorMinor crateVersion;

  current = {
    version = minor;
    unreleased = lib.hasInfix "-" crateVersion;
    docs = null;
  };

  # The docs directory of a release.
  releaseDocs = release: release.docs or "${fetchFromGitHub {
    owner = "nix-community";
    repo = "crate2nix";
    inherit (release) rev hash;
  }}/docs";

  previousMinor = "${lib.versions.major minor}.${toString (lib.toInt (lib.versions.minor minor) - 1)}";

  sources =
    if lib.any (release: release.version == minor) releases then
      throw ''
        docs/releases.nix lists ${minor}, but crate2nix/Cargo.toml still has the version ${crateVersion}.
        After a release, bump it to the next alpha version, see RELEASE.md.
      ''
    else if lib.versions.minor minor != "0" && (lib.head releases).version != previousMinor then
      throw ''
        crate2nix/Cargo.toml has the version ${crateVersion}, but the first release in docs/releases.nix is not ${previousMinor}.
        After a release, add it there so that its docs stay published, see RELEASE.md.
      ''
    else
      [ current ] ++ map
        (release: {
          inherit (release) version;
          unreleased = false;
          docs = releaseDocs release;
        })
        releases;

  latest = (lib.findFirst (v: !v.unreleased) current sources).version;

  versions = map
    (v: {
      inherit (v) version unreleased;
      latest = v.version == latest;
    })
    sources;

  # Shared by all versions.
  npmDeps = fetchNpmDeps {
    name = "docs-npm-deps";
    src = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [ ./package.json ./package-lock.json ];
    };
    hash = "sha256-S3iUQUOmX0Od5Ii5PH2ooz5wwBID8x1R7xYFO16Q0h4=";
  };

  site = { version, docs, ... }: buildNpmPackage {
    pname = "docs";
    inherit version;

    inherit nodejs;

    src =
      nix-gitignore.gitignoreSource [
        ".vscode"
        "README.md"
        ".gitignore"
        "nix"
        "*.nix"
        "*.py"
      ]
        ./.;

    # The links in the docs have no version.
    postPatch = lib.optionalString (docs != null) ''
      rm -rf src/content/docs src/assets
      cp -r --no-preserve=mode ${docs}/src/content/docs src/content/docs
      if test -e ${docs}/src/assets; then
        cp -r --no-preserve=mode ${docs}/src/assets src/assets
      fi
    '' + ''
      find src/content/docs -name '*.md*' -exec \
        sed -i -E 's#(\]\(|href=")/crate2nix/#\1/crate2nix/${version}/#g' {} +
    '';

    env = {
      DOCS_VERSION = version;
      DOCS_VERSIONS = builtins.toJSON versions;
      DOCS_IS_RELEASE = if docs != null then "1" else "0";

      # Make sharp use its prebuilt libvips from the npm cache, never a system one.
      SHARP_IGNORE_GLOBAL_LIBVIPS = "1";
    };

    installPhase = ''
      runHook preInstall
      cp -pr --reflink=auto dist $out/
      runHook postInstall
    '';

    inherit npmDeps;
  };

  # Newest first, but the latest release before all others.
  redirectOrder = [ latest ] ++ lib.remove latest (map (v: v.version) versions);
in
runCommand "crate2nix-docs"
{
  nativeBuildInputs = [ python3 ];
  passthru = { inherit minor releases; };
} ''
  mkdir $out
  ${lib.concatMapStrings (v: ''
    cp -r --no-preserve=mode ${site v} $out/${v.version}
  '') sources}

  # GitHub Pages only uses the 404 page at the root.
  cp $out/${latest}/404.html $out/404.html

  # The old URLs of pages that moved.
  python3 ${./moved_pages.py} $out ${./moved-pages.json} ${toString (map (v: v.version) versions)}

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

  python3 ${./check_site.py} $out ${lib.escapeShellArg (builtins.toJSON versions)} ${minor} \
    ${../README.md} ${../CHANGELOG.md} ${../CONTRIBUTING.md} ${../out-of-tree-sources.md} \
    ${./README.md} ${../tools.nix} ${../lib} ${../nix} ${../crate2nix/Cargo.toml} ${../crate2nix/src} ${../crate2nix/templates}
''
