#
# Some tools that might be useful in builds.
#
# Part of the "public" API of crate2nix in the sense that we will try to
# avoid breaking the API and/or mention breakages in the CHANGELOG.
#

{ pkgs ? import ./nix/nixpkgs.nix { config = { }; }
, lib ? pkgs.lib
, stdenv ? pkgs.stdenv
, strictDeprecation ? true
}:
let
  cargoNix = pkgs.callPackage ./crate2nix/Cargo.nix { inherit strictDeprecation; };
  crate2nix = cargoNix.rootCrate.build;
in
rec {

  /* Returns a derivation containing the whole top-level function generated 
    by crate2nix (`Cargo.nix`) which is typically called with `pkgs.callPackage`.

    name: will be part of the derivation name
    src: the source that is needed to build the crate, usually the
    crate/workspace root directory
    cargoToml: Path to the Cargo.toml file relative to src, "Cargo.toml" by
    default.
  */
  generatedCargoNix =
    { name
    , src
    , cargoToml ? "Cargo.toml"
    , additionalCargoNixArgs ? [ ]
    , additionalCrateHashes ? internal.parseOptHashesFile
        (src + "/crate-hashes.json")
    , cargo ? pkgs.cargo
    }:
    let
      crateDir = dirOf (src + "/${cargoToml}");
      vendor = internal.vendorSupport rec {
        inherit crateDir;
        lockFiles = internal.gatherLockFiles crateDir;
        hashes = internal.gatherHashes (lockFiles) // additionalCrateHashes;
      };
    in
    stdenv.mkDerivation {
      name = "${name}-crate2nix";

      buildInputs = [ cargo crate2nix pkgs.jq ];
      preferLocalBuild = true;

      inherit src;
      phases = [ "unpackPhase" "buildPhase" ];

      buildPhase = ''
        set -e

        mkdir -p "$out/cargo"

        export CARGO_HOME="$out/cargo"
        export HOME="$out"

        cp ${vendor.cargoConfig} $out/cargo/config

        crate_hashes="$out/crate-hashes.json"
        echo -n '${builtins.toJSON vendor.extendedHashes}' | jq > "$crate_hashes"
        # Remove last trailing newline, which crate2nix doesn't (yet) include
        truncate -s -1 "$crate_hashes"

        crate2nix_options=""
        if [ -r ./${cargoToml} ]; then
          crate2nix_options+=" -f ./${cargoToml}"
        fi

        if test -r "./crate2nix.json" ; then
          cp "./crate2nix.json" "$out/crate2nix.json"
          crate2nix_options+=" -c $out/crate2nix.json"
        fi

        if test -r "${src}/crate2nix-sources" ; then
          ln -s "${src}/crate2nix-sources" "$out/crate2nix-sources"
        fi

        set -x

        crate2nix generate \
          $crate2nix_options \
          -o "Cargo-generated.nix" \
          -h "$crate_hashes" \
          ${lib.escapeShellArgs additionalCargoNixArgs} || {
          { set +x; } 2>/dev/null
          echo "crate2nix failed." >&2
          echo "== cargo/config (BEGIN)" >&2
          sed 's/^/    /' $out/cargo/config >&2
          echo ""
          echo "== cargo/config (END)" >&2
            echo ""
            echo "== crate-hashes.json (BEGIN)" >&2
          if [ -r $crate_hashes ]; then
            sed 's/^/    /' $crate_hashes >&2
            echo ""
          else
            echo "$crate_hashes missing"
          fi
          echo "== crate-hashes.json (END)" >&2
          echo ""
          echo "== ls -la (BEGIN)" >&2
          ls -la
          echo "== ls -la (END)" >&2
          exit 3
        }
        { set +x; } 2>/dev/null

        if test -r "./crate-hashes.json" ; then
          set -x
          diff -u "./crate-hashes.json" $crate_hashes
         { set +x; } 2>/dev/null
        fi

        cp -r . $out/crate

        echo "import ./crate/Cargo-generated.nix" > $out/default.nix
      '';

    };

  # Applies the default arguments from pkgs to the generated `Cargo.nix` file.
  #
  # name: will be part of the derivation name
  # src: the source that is needed to build the crate, usually the crate/workspace root directory
  # cargoToml: Path to the Cargo.toml file relative to src, "Cargo.toml" by default.
  appliedCargoNix = { cargoToml ? "Cargo.toml", ... } @ args:
    pkgs.callPackage (generatedCargoNix args) { };

  generate =
    cargoNix.internal.deprecationWarning
      "crate2nix/tools.nix: generate deprecated since 0.7. Use generatedCargoNix instead."
      generatedCargoNix;
  generated =
    cargoNix.internal.deprecationWarning
      "crate2nix/tools.nix: generated deprecated since 0.7. Use appliedCargoNix in instead."
      appliedCargoNix;

  internal = rec {
    # Helper to check if any value in a nested structure has workspace = true
    hasWorkspaceTrue = value:
      if builtins.isAttrs value then
        ((value.workspace or false) == true)
        || lib.any hasWorkspaceTrue (builtins.attrValues value)
      else if builtins.isList value then
        lib.any hasWorkspaceTrue value
      else
        false;

    # Resolve a single dependency that may use workspace inheritance
    resolveDependency = workspaceDeps: name: dep:
      if builtins.isAttrs dep && (dep.workspace or false) == true then
        let
          baseDep = workspaceDeps.${name}
            or (throw "Workspace dependency ${name} not found");
          baseDepAttrs =
            if builtins.isString baseDep then { version = baseDep; } else baseDep;
          overrides = lib.filterAttrs (k: v: k != "workspace") dep;
        in
        baseDepAttrs // overrides
      else
        dep;

    # Resolve workspace inheritance in a Cargo.toml attrset
    resolveWorkspaceInheritance = cargoToml: workspaceCargoToml:
      let
        workspaceDeps = workspaceCargoToml.workspace.dependencies or { };
        workspacePackage = workspaceCargoToml.workspace.package or { };

        resolveDeps = deps:
          lib.mapAttrs (resolveDependency workspaceDeps) deps;

        resolvePackageField = field: value:
          if builtins.isAttrs value && (value.workspace or false) == true then
            workspacePackage.${field}
              or (throw "Workspace package.${field} not found")
          else
            value;
      in
      cargoToml // {
        package = lib.mapAttrs resolvePackageField (cargoToml.package or { });
      }
      // lib.optionalAttrs (cargoToml ? dependencies) {
        dependencies = resolveDeps cargoToml.dependencies;
      }
      // lib.optionalAttrs (cargoToml ? dev-dependencies) {
        dev-dependencies = resolveDeps cargoToml.dev-dependencies;
      }
      // lib.optionalAttrs (cargoToml ? build-dependencies) {
        build-dependencies = resolveDeps cargoToml.build-dependencies;
      }
      // lib.optionalAttrs (cargoToml ? target) {
        target = lib.mapAttrs
          (targetName: targetCfg:
            targetCfg
            // lib.optionalAttrs (targetCfg ? dependencies) {
              dependencies = resolveDeps targetCfg.dependencies;
            }
            // lib.optionalAttrs (targetCfg ? dev-dependencies) {
              dev-dependencies = resolveDeps targetCfg.dev-dependencies;
            }
            // lib.optionalAttrs (targetCfg ? build-dependencies) {
              build-dependencies = resolveDeps targetCfg.build-dependencies;
            }
          )
          cargoToml.target;
      };

    # Unpack sources and add a .cargo-checksum.json file to make cargo happy.
    unpacked = { sha256, src }:
      assert builtins.isString sha256;
      assert builtins.isAttrs src;

      pkgs.runCommand (lib.removeSuffix ".tar.gz" src.name) { }
        ''
          mkdir -p $out
          tar -xzf ${src} --strip-components=1 -C $out
          echo '{"package":"${sha256}","files":{}}' > $out/.cargo-checksum.json
        '';

    sourceType = { source ? null, ... } @ package:
      assert source == null || builtins.isString source;

      if source == null then
        null
      else if source == "registry+https://github.com/rust-lang/crates.io-index" then
        "crates-io"
      else if lib.hasPrefix "git+" source then
        "git"
      else
        builtins.throw "unknown source type: ${source}";

    # Extracts URL and rev from a git source URL.
    #
    # Crude, should be more robust :(
    parseGitSource = source:
      assert builtins.isString source;
      let
        withoutGitPlus = lib.removePrefix "git+" source;
        splitHash = lib.splitString "#" withoutGitPlus;
        preFragment = builtins.elemAt splitHash 0;
        fragment =
          if builtins.length splitHash >= 2
          then builtins.elemAt splitHash 1
          else null;
        splitQuestion = lib.splitString "?" preFragment;
        preQueryParams = builtins.elemAt splitQuestion 0;
        queryParamsList = lib.optionals
          (builtins.length splitQuestion >= 2)
          (lib.splitString "&" (builtins.elemAt splitQuestion 1));
        kv = s:
          let
            l = lib.splitString "=" s;
            key = builtins.elemAt l 0;
          in
          {
            # Cargo supports using the now-obsoleted "ref" key in place of
            # "branch"; see cargo-vendor source
            name =
              if key == "ref"
              then "branch"
              else key;
            value = builtins.elemAt l 1;
          };
        queryParams = builtins.listToAttrs (map kv queryParamsList);
      in
      assert builtins.length splitHash <= 2;
      assert builtins.length splitQuestion <= 2;
      queryParams // {
        url = preQueryParams;
        urlFragment = fragment;
      };

    gatherLockFiles = crateDir:
      let
        fromCrateDir =
          if builtins.pathExists (crateDir + "/Cargo.lock")
          then [ (crateDir + "/Cargo.lock") ]
          else [ ];
        fromSources =
          if builtins.pathExists (crateDir + "/crate2nix-sources")
          then
            let
              subdirsTypes = builtins.readDir (crateDir + "/crate2nix-sources");
              subdirs = builtins.attrNames subdirsTypes;
              toLockFile = subdir: (crateDir + "/crate2nix-sources/${subdir}/Cargo.lock");
            in
            builtins.map toLockFile subdirs
          else [ ];
      in
      fromCrateDir ++ fromSources;

    parseOptHashesFile = hashesFile: lib.optionalAttrs
      (builtins.pathExists hashesFile)
      (builtins.fromJSON (builtins.readFile hashesFile));

    gatherHashes = lockFiles:
      let
        hashesFiles = builtins.map
          (cargoLock: "${dirOf cargoLock}/crate-hashes.json")
          lockFiles;

        parsedFiles = builtins.map parseOptHashesFile hashesFiles;
      in
      lib.foldl (a: b: a // b) { } parsedFiles;

    vendorSupport =
      { crateDir ? ./.
      , lockFiles ? [ ]
      , hashes ? { }
      }:
      rec {
        toPackageId = { name, version, source, ... }:
          "${name} ${version} (${source})";

        # New-format package ID matching cargo 1.78+, used as crate-hashes.json
        # keys for git dependencies pinned to a `rev`. Strips the commit
        # fragment from the Cargo.lock source URL and replaces it with
        # "name@version".
        toHashKey = { name, version, source, ... }:
          let sourceBase = builtins.head (lib.splitString "#" source);
          in "${sourceBase}#${name}@${version}";

        locked =
          let
            parseFile = cargoLock: lib.importTOML cargoLock;
            allParsedFiles = builtins.map parseFile lockFiles;
            merge = merged: lock:
              {
                package = merged.package ++ lock.package or [ ];
                metadata = merged.metadata // lock.metadata or { };
              };
          in
          lib.foldl merge { package = [ ]; metadata = { }; } allParsedFiles;

        # Whether a git dependency is pinned with `rev = "..."`. Only then
        # does its cargo package ID contain the commit.
        isPinnedGitSource = { source, ... }: (parseGitSource source) ? rev;

        # The crate-hashes.json key for the hash of a git package, as computed
        # by `git_cache_keys` in crate2nix/src/prefetch.rs: the legacy package
        # ID format, which ends with the commit. Package IDs without the
        # commit cannot be used for dependencies on a branch or tag because
        # the hash changes when the branch or tag moves.
        toGitHashKey = { name, version, source, ... }:
          let
            parsed = parseGitSource source;
            sourceBase = builtins.head (lib.splitString "#" source);
          in
          "${name} ${version} (${sourceBase}#${parsed.rev or parsed.urlFragment})";

        # All keys crate2nix might look up the hash of a git package under.
        # The legacy package ID (`toPackageId`) ends with the full commit and
        # differs from `toGitHashKey` if `rev` is a short commit hash. It is
        # the key crate2nix uses with cargo < 1.77.
        gitHashKeys = attrs:
          lib.unique ([ (toGitHashKey attrs) (toPackageId attrs) ]
            ++ lib.optional (isPinnedGitSource attrs) (toHashKey attrs));

        # Returns a list of { name, value } with the hash of the git package
        # under all keys from `gitHashKeys`.
        mkGitHashes = { source, ... }@attrs:
          let
            parsed = parseGitSource source;
            src = builtins.fetchGit ({
              submodules = true;
              inherit (parsed) url;
              rev =
                if isNull parsed.urlFragment
                then parsed.rev
                else parsed.urlFragment;
            } // (if (parsed ? branch || parsed ? tag)
            then { ref = parsed.branch or "refs/tags/${parsed.tag}"; }
            else { allRefs = true; })
            );
            hash = pkgs.runCommand "hash-of-${attrs.name}" { nativeBuildInputs = [ pkgs.nix ]; } ''
              echo -n "$(nix-hash --type sha256 --base32 ${src})" > $out
            '';
            keys = gitHashKeys attrs;
            # All of these keys identify the locked commit.
            knownKeys = builtins.filter (key: hashes ? ${key})
              (keys ++ [ (toPackageId attrs) ]);
            # Fetching git submodules with builtins.fetchGit is only supported in nix > 2.3
            value =
              if knownKeys != [ ]
              then hashes.${builtins.head knownKeys}
              else if lib.versionAtLeast builtins.nixVersion "2.4"
              then builtins.readFile hash
              else builtins.throw "Checksum for ${toGitHashKey attrs} not found in `hashes`";
          in
          map (name: { inherit name value; }) keys;

        extendedHashes = hashes
          // builtins.listToAttrs (lib.concatMap mkGitHashes (packagesByType.git or [ ]));

        packages =
          let
            packagesWithDuplicates = assert builtins.isList locked.package; locked.package;
            packagesWithoutLocal = builtins.filter (p: p ? source) packagesWithDuplicates;
            packageById = package: { name = toPackageId package; value = package; };
            packagesById = builtins.listToAttrs (builtins.map packageById packagesWithoutLocal);
          in
          builtins.attrValues packagesById;
        packagesWithType = builtins.filter (pkg: (sourceType pkg) != null) packages;
        packagesByType = lib.groupBy sourceType packagesWithType;

        # Returns a derivation with all the transitive dependencies in
        # sub directories suitable for cargo vendoring.
        vendoredSources =
          let
            crateSources =
              builtins.map
                (
                  package:
                  let
                    fetcher = fetchers.${sourceType package};
                    source = fetcher package;
                  in
                  {
                    # We are using the store path (without the store directory)
                    # as the name of a symlink, and don't care about store
                    # store path we got that string one. It will in fact be
                    # tract in the value's string context anyways.
                    #
                    # This is needed for Nixpkgs 22.11 and beyond where the
                    # names are deduplicated with an attrset, and attrset keys
                    # are required to not have a string context.
                    name = builtins.baseNameOf (builtins.unsafeDiscardStringContext source);
                    path = source;
                  }
                )
                packagesWithType;
          in
          pkgs.linkFarm "deps" crateSources;

        cargoConfig =
          let
            gitSourceConfig =
              { source, ... }@attrs:

                assert builtins.isString source;
                let
                  parsed = parseGitSource source;
                in
                ''

                [source."${lib.removePrefix "git+" source}"]
                git = "${parsed.url}"
                ${lib.optionalString (parsed ? rev) ''rev = "${parsed.rev}"''}
                ${lib.optionalString (parsed ? tag) ''tag = "${parsed.tag}"''}
                ${lib.optionalString (parsed ? branch) ''branch = "${parsed.branch}"''}
                replace-with = "vendored-sources"
              '';
            gitSources = packagesByType."git" or [ ];
            uniqueBy = f:
              lib.foldl' (acc: e: if lib.elem (f e) (map f acc) then acc else acc ++ [ e ]) [ ];
            gitSourcesUnique = uniqueBy (c: c.source) gitSources;
            gitSourceConfigs = builtins.map gitSourceConfig gitSourcesUnique;
            gitSourceConfigsString = lib.concatStrings gitSourceConfigs;
          in
          pkgs.writeText
            "vendor-config"
            ''
              [source.crates-io]
              replace-with = "vendored-sources"
              ${gitSourceConfigsString}

              [source.vendored-sources]
              directory = "${vendoredSources}"
            '';

        # Fetchers by source type that can fetch the package source.
        fetchers = {
          "crates-io" = { name, version, source, ... } @ package:
            assert (sourceType package) == "crates-io";
            let
              packageId = toPackageId package;
              sha256 =
                package.checksum
                  or locked.metadata."checksum ${packageId}"
                  or (builtins.throw "Checksum for ${packageId} not found in Cargo.lock");
            in
            unpacked {
              src = pkgs.fetchurl {
                name = "crates-io-${name}-${version}.tar.gz";
                # https://www.pietroalbini.org/blog/downloading-crates-io/
                # Not rate-limited, CDN URL.
                url = "https://static.crates.io/crates/${name}/${name}-${version}.crate";
                inherit sha256;
              };
              inherit sha256;
            };

          "git" = { name, version, source, ... } @ package:
            assert (sourceType package) == "git";
            let
              sha256 = extendedHashes.${toGitHashKey package};
              parsed = parseGitSource source;
              src = pkgs.fetchgit {
                name = "${name}-${version}";
                inherit sha256;
                inherit (parsed) url;
                rev =
                  if isNull parsed.urlFragment
                  then parsed.rev
                  else parsed.urlFragment;
              };

              allCargoTomls = lib.filter
                (lib.hasSuffix "Cargo.toml")
                (lib.filesystem.listFilesRecursive src);

              getCrateNameFromPath = path:
                let
                  cargoTomlCrate = builtins.fromTOML (builtins.readFile path);
                in
                  cargoTomlCrate.package.name or null;

              packageCargoToml =
                builtins.head
                  (builtins.filter
                    (to_filter:
                      (getCrateNameFromPath to_filter) == name
                    )
                    allCargoTomls);

              pathToExtract = lib.removeSuffix "Cargo.toml" packageCargoToml;

              rootCargoTomlPath = "${src}/Cargo.toml";
              rootCargo =
                if builtins.pathExists rootCargoTomlPath
                then builtins.fromTOML (builtins.readFile rootCargoTomlPath)
                else { };
              isWorkspace = rootCargo ? workspace;

              # Check if this crate uses workspace inheritance
              crateCargoTomlParsed =
                builtins.fromTOML (builtins.readFile packageCargoToml);
              usesWorkspaceInheritance =
                isWorkspace && hasWorkspaceTrue crateCargoTomlParsed;

              # Resolve workspace inheritance by inlining dependency specs
              resolvedCargoToml =
                resolveWorkspaceInheritance crateCargoTomlParsed rootCargo;
              patchedCargoTomlFile =
                (pkgs.formats.toml { }).generate
                  "${name}-Cargo.toml"
                  resolvedCargoToml;
            in
            pkgs.runCommand (lib.removeSuffix ".tar.gz" src.name) { }
              (if usesWorkspaceInheritance then
                ''
                  mkdir -p $out
                  shopt -s dotglob
                  for f in ${pathToExtract}/*; do
                    if [ "$(basename "$f")" != "Cargo.toml" ]; then
                      cp -apR "$f" $out/
                    fi
                  done
                  shopt -u dotglob
                  cp ${patchedCargoTomlFile} $out/Cargo.toml
                  echo '{"package":null,"files":{}}' > $out/.cargo-checksum.json
                ''
              else
                ''
                  mkdir -p $out
                  cp -apR ${pathToExtract}/* $out
                  echo '{"package":null,"files":{}}' > $out/.cargo-checksum.json
                '');

        };
      };
  };
}
