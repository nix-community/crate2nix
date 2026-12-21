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
  # As in crate2nix/default.nix: crate2nix's Nix library in the store, the
  # default for a Cargo.nix that doesn't embed it (`--no-embed-lib`).
  crate2nix = cargoNix.rootCrate.build.override {
    crateOverrides = pkgs.defaultCrateOverrides // {
      crate2nix = _: {
        CRATE2NIX_LIB = import ./nix/crate2nix-lib.nix;
      };
    };
  };
  # For functions with an argument `crate2nix`.
  defaultCrate2nix = crate2nix;
in
rec {

  /* Returns a derivation containing the whole top-level function generated
    by crate2nix (`Cargo.nix`) which is typically called with `pkgs.callPackage`.

    name: will be part of the derivation name
    src: the source that is needed to build the crate, usually the
    crate/workspace root directory. If it is a path or a filtered source
    (`lib.cleanSourceWith`, `lib.fileset.toSource`), it is cleaned with the
    default filter for local crates (see `defaultLocalCratesFileset`).
    cargoToml: Path to the Cargo.toml file relative to src, "Cargo.toml" by
    default.
    generateEnv: Environment variables for `crate2nix generate` and its
    subprocesses (e.g. cargo metadata), not for the generated crate builds.
    cargoLock: Optional path to a Cargo.lock file to use instead of the one in
    src, if any. It is copied next to `cargoToml` before generating, so
    `cargoToml` should be the workspace root. Useful for libraries without a
    checked-in Cargo.lock, or to test against several lock files, e.g. with
    minimal and latest dependency versions.
    manifestsOnly: if true, only the files that `crate2nix generate` needs
    (manifests, lock files including `cargoLock`, crate2nix configuration and
    empty placeholders for target roots and other files that cargo reads) are
    the input of the derivation, so that editing a source file doesn't
    generate `Cargo.nix` again. Then `Cargo.nix` must be called with a
    `crate2nixConfig` module that sets `localCratesSrc = path: src + path`,
    which `appliedCargoNix` does.
    Requires `src` to be a path or a filtered source.
    embedLib: whether `Cargo.nix` embeds crate2nix's Nix library (default
    `true`). With `false` (`crate2nix generate --no-embed-lib`), `Cargo.nix`
    takes it as its `crate2nixLib` argument instead; `appliedCargoNix`
    passes it. `"embedLib": false` in the project's
    `crate2nix-generate.json` wins over the default.
  */
  generatedCargoNix =
    { name
    , src
    , cargoToml ? "Cargo.toml"
    , additionalCargoNixArgs ? [ ]
    , generateEnv ? { }
    , additionalCrateHashes ? internal.parseOptHashesFile
        (src + "/crate-hashes.json")
    , cargo ? pkgs.cargo
    , cargoLock ? null
    , manifestsOnly ? false
    , embedLib ? true
    }:
    let
      # Scope these variables to the generator. Keep the command (and thus
      # the derivation) unchanged when no variables were requested.
      envArgs = lib.mapAttrsToList
        (name: value:
          assert lib.assertMsg (builtins.match "[a-zA-Z_][a-zA-Z0-9_]*" name != null)
            "generatedCargoNix: invalid environment variable name '${name}'";
          "${name}=${value}")
        generateEnv;
      envPrefix = lib.optionalString (envArgs != [ ]) "env ${lib.escapeShellArgs envArgs} ";
      crateDir = dirOf (src + "/${cargoToml}");
      vendor = internal.vendorSupport rec {
        inherit crateDir;
        lockFiles =
          let
            gathered = internal.gatherLockFiles crateDir;
            fromCrateDir = crateDir + "/Cargo.lock";
          in
          if cargoLock == null
          then gathered
          # Replace the Cargo.lock from src, keep those of crate2nix-sources.
          else [ cargoLock ] ++ lib.remove fromCrateDir gathered;
        hashes = internal.gatherHashes (lockFiles) // additionalCrateHashes;
      };
      cleanedSrc = internal.cleanGenerationSrc src;
      manifests =
        if manifestsOnly
        then
          assert lib.assertMsg (internal.isPathSource src)
            "generatedCargoNix: manifestsOnly requires src to be a path or a filtered source of a path (lib.cleanSourceWith, lib.fileset.toSource)";
          internal.manifestsOnlySrc { src = cleanedSrc; inherit cargoToml; }
        else null;
      inputSrc = if manifestsOnly then manifests.src else cleanedSrc;
      # crate2nix.json, the deprecated name of crate2nix-generate.json, in a
      # path source. (crate2nix only warns in the build log, and about a copy.)
      deprecatedGenerateJson =
        if internal.isPathSource src
        then (if builtins.isPath src then src else src.origSrc) + "/crate2nix.json"
        else null;
    in
    stdenv.mkDerivation {
      name = lib.warnIf (deprecatedGenerateJson != null && builtins.pathExists deprecatedGenerateJson)
        "generatedCargoNix: ${toString deprecatedGenerateJson} is deprecated: rename it to crate2nix-generate.json once everyone who generates Cargo.nix for the project uses crate2nix 0.16 or later (the old name will stop working in a later release)."
        "${name}-crate2nix";

      buildInputs = [ cargo crate2nix pkgs.jq ];
      preferLocalBuild = true;

      src = inputSrc;
      phases = [ "unpackPhase" "buildPhase" ];

      ${if manifestsOnly then "placeholders" else null} =
        lib.concatMapStrings (path: path + "\n") manifests.placeholders;
      ${if manifestsOnly then "passAsFile" else null} = [ "placeholders" ];

      buildPhase = ''
        set -e

        ${lib.optionalString manifestsOnly ''
          # Empty placeholders for the target roots and other files that
          # cargo metadata reads.
          while IFS= read -r placeholder; do
            mkdir -p "$(dirname "$placeholder")"
            [ -e "$placeholder" ] || touch "$placeholder"
          done < "$placeholdersPath"
        ''}

        mkdir -p "$out/cargo"

        export CARGO_HOME="$out/cargo"
        export HOME="$out"

        cp ${vendor.cargoConfig} $out/cargo/config
      '' + lib.optionalString (cargoLock != null) ''

        install -m 644 ${cargoLock} ${lib.escapeShellArg (dirOf cargoToml)}/Cargo.lock
      '' + ''

        crate_hashes="$out/crate-hashes.json"
        echo -n '${builtins.toJSON vendor.extendedHashes}' | jq > "$crate_hashes"
        # Remove last trailing newline, which crate2nix doesn't (yet) include
        truncate -s -1 "$crate_hashes"

        crate2nix_options=""
        if [ -r ./${cargoToml} ]; then
          crate2nix_options+=" -f ./${cargoToml}"
        fi

        # The settings of `crate2nix generate`; crate2nix.json is their
        # deprecated name, which crate2nix still reads (with a warning).
        if test -r "./crate2nix-generate.json" && test -r "./crate2nix.json" ; then
          echo "Found both crate2nix-generate.json and crate2nix.json, the former name of" \
            "crate2nix-generate.json: merge them into crate2nix-generate.json and remove crate2nix.json." >&2
          exit 1
        fi
        # Copied under the new name, so that crate2nix doesn't warn about a
        # file in the store (generatedCargoNix warns while evaluating instead).
        for generate_json in crate2nix-generate.json crate2nix.json ; do
          if test -r "./$generate_json" ; then
            cp "./$generate_json" "$out/crate2nix-generate.json"
            crate2nix_options+=" -c $out/crate2nix-generate.json"
          fi
        done

        if test -r "${inputSrc}/crate2nix-sources" ; then
          ln -s "${inputSrc}/crate2nix-sources" "$out/crate2nix-sources"
        fi

        set -x

        ${envPrefix}crate2nix generate \
          $crate2nix_options \
          -o "Cargo-generated.nix" \
          -h "$crate_hashes" \
          ${lib.escapeShellArgs (lib.optional (!embedLib && !(builtins.elem "--no-embed-lib" additionalCargoNixArgs)) "--no-embed-lib" ++ additionalCargoNixArgs)} || {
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

        # A crate-hashes.json in src matches the Cargo.lock in src, not cargoLock.
        if ${lib.boolToString (cargoLock == null)} && test -r "./crate-hashes.json" ; then
          set -x
          diff -u "./crate-hashes.json" $crate_hashes
         { set +x; } 2>/dev/null
        fi

        cp -r . $out/crate

        ${if manifestsOnly then ''
          cp ${internal.manifestsOnlyDefaultNix} $out/default.nix
        '' else ''
          echo "import ./crate/Cargo-generated.nix" > $out/default.nix
        ''}
      '';

    };

  /* A check that a checked-in `Cargo.nix` is up to date: a derivation that
    runs the `crate2nix generate` command in its header again and fails if the
    result differs. Only the manifests, lock files and crate2nix's files are
    inputs, so that editing a source file doesn't run it again.

    src: the root of the git repository (or of the project).
    cargoNix: the path of the `Cargo.nix` relative to src.
    cargo: for `cargo metadata`; use the one that you generate with.
    crate2nix: the crate2nix to generate with; use the one that you generate
    with. By default, that of this tools.nix.
  */
  cargoNixUpToDate =
    { src
    , cargoNix ? "Cargo.nix"
    , cargo ? pkgs.cargo
    , crate2nix ? defaultCrate2nix
    }:
    let
      fail = message: throw "crate2nix: cargoNixUpToDate: ${cargoNix} ${message}";
      segments = internal.pathSegments;
      # Also takes a flake or a string.
      root =
        if builtins.isPath src then src
        else if internal.isPathSource src then src.origSrc
        else /. + builtins.unsafeDiscardStringContext (toString src);
      checkedIn = root + "/${cargoNix}";

      # `#   "generate" "-f" "./Cargo.toml"`, in the second line, or in the
      # third line of files of older versions.
      commandLine =
        lib.findFirst (lib.hasPrefix "#   \"generate\"")
          (fail "has no `crate2nix generate` command in its header.")
          (lib.take 5 (lib.splitString "\n" (builtins.readFile checkedIn)));
      # The arguments are Nix strings: JSON except for `\$`.
      unescape = match: builtins.fromJSON
        (builtins.replaceStrings [ "\\\\" "\\$" ] [ "\\\\" "$" ] (builtins.head match));
      arguments = map unescape
        (lib.filter builtins.isList (builtins.split ''("([^"\\]|\\.)*")'' commandLine));
      # The values of an option: `-f x y`, `-fx`, `-f=x`, `--cargo-toml=x`.
      valuesOf = short: long:
        let
          values = (lib.foldl'
            (state: argument:
              if argument == short || argument == long then state // { active = true; }
              else if lib.hasPrefix "${long}=" argument then {
                active = false;
                values = state.values ++ [ (lib.removePrefix "${long}=" argument) ];
              }
              else if lib.hasPrefix short argument then {
                active = false;
                values = state.values ++ [ (lib.removePrefix "=" (lib.removePrefix short argument)) ];
              }
              else if lib.hasPrefix "-" argument then state // { active = false; }
              else if state.active then state // { values = state.values ++ [ argument ]; }
              else state)
            { active = false; values = [ ]; }
            arguments).values;
        in
        map
          (value:
            if lib.hasPrefix "/" value
            then fail "was generated with the absolute path ${value}. Generate it with a path relative to the current directory."
            else value)
          values;
      orDefault = default: values: if values == [ ] then [ default ] else values;

      # The command ran where its output is `cargoNix`.
      output = segments (lib.head (orDefault "Cargo.nix" (valuesOf "-o" "--output")));
      path = segments cargoNix;
      depth = lib.length path - lib.length output;
      directory =
        if depth >= 0 && lib.drop depth path == output
        then lib.concatStringsSep "/" (lib.take depth path)
        else fail "was generated with the output path ${lib.concatStringsSep "/" output}, from which the directory of the command can't be told. Generate it with a path below the current directory.";
      inDirectory = file:
        let path = internal.normalizeRelativePath "${directory}/${file}"; in
        if path == null then fail "was generated with ${file}, which is outside of `src`." else path;

      cargoTomls = map inDirectory (orDefault "Cargo.toml" (valuesOf "-f" "--cargo-toml"));
      crateHashes = inDirectory (lib.head (orDefault
        (lib.concatStringsSep "/" (lib.init output ++ [ "crate-hashes.json" ]))
        (valuesOf "-h" "--crate-hashes")));
      crateDirs = map (cargoToml: dirOf (root + "/${cargoToml}")) cargoTomls;
      vendor = internal.vendorSupport rec {
        crateDir = lib.head crateDirs;
        lockFiles = lib.unique (lib.concatMap internal.gatherLockFiles crateDirs);
        hashes = internal.gatherHashes lockFiles // internal.parseOptHashesFile (root + "/${crateHashes}");
      };
      manifests = internal.manifestsOnlySrc {
        src = internal.cleanGenerationSrc (if internal.isPathSource src then src else root);
        cargoToml = lib.head cargoTomls;
        extraFiles = map inDirectory
          (valuesOf "-c" "--config" ++ valuesOf "-r" "--registry-hashes");
      };
      command = "crate2nix ${lib.escapeShellArgs arguments}";
      location = if directory == "" then "in the root of the repository" else "in ${directory}";
    in
    stdenv.mkDerivation {
      name = "cargo-nix-up-to-date";
      nativeBuildInputs = [ cargo crate2nix ];
      preferLocalBuild = true;
      inherit (manifests) src;
      phases = [ "unpackPhase" "buildPhase" ];
      placeholders = lib.concatMapStrings (path: path + "\n") manifests.placeholders;
      crateHashes = builtins.toJSON vendor.extendedHashes;
      passAsFile = [ "placeholders" "crateHashes" ];
      checkedIn = builtins.path { path = checkedIn; name = "Cargo.nix"; };
      buildPhase = ''
        while IFS= read -r placeholder; do
          mkdir -p "$(dirname "$placeholder")"
          [ -e "$placeholder" ] || touch "$placeholder"
        done < "$placeholdersPath"

        export CARGO_HOME="$TMPDIR/cargo-home" HOME="$TMPDIR/home"
        mkdir -p "$CARGO_HOME" "$HOME"
        cp ${vendor.cargoConfig} "$CARGO_HOME/config.toml"
        # crate2nix looks for .cargo/config.toml up to the root of the repository.
        mkdir .git
        # Directories without manifests aren't in the source.
        mkdir -p ${lib.escapeShellArgs (map (file: "./${dirOf file}") [ cargoNix crateHashes ])} ./${lib.escapeShellArg directory}
        # With the hashes of all git dependencies in Cargo.lock: crate2nix would
        # fetch those without.
        cp --remove-destination "$crateHashesPath" ${lib.escapeShellArg crateHashes}

        cd ./${lib.escapeShellArg directory}
        ${command} || {
          echo
          echo ${lib.escapeShellArg "error: can't generate ${cargoNix}. Is Cargo.lock up to date and checked in? This ran ${location}:"}
          echo ${lib.escapeShellArg "  ${command}"}
          exit 1
        }
        if ! diff -u "$checkedIn" ${lib.escapeShellArg (lib.concatStringsSep "/" output)} > "$TMPDIR/diff"; then
          head -n 60 "$TMPDIR/diff"
          echo
          echo ${lib.escapeShellArg "error: ${cargoNix} is out of date. Run this ${location} and commit the result:"}
          echo ${lib.escapeShellArg "  ${command}"}
          exit 1
        fi
        touch $out
      '';
    };

  /* Generates `Cargo.nix` with `generatedCargoNix` and calls it with
    `pkgs.callPackage`.

    Takes the arguments of `generatedCargoNix` (name, src, cargoToml,
    cargoLock, manifestsOnly, ...) and of `Cargo.nix` (rootFeatures,
    buildRustCrateForPkgs, crate2nixConfig, ...): every argument that
    `generatedCargoNix` doesn't take is passed on to `Cargo.nix`. An
    argument that is null is not passed on, so that `Cargo.nix` uses its
    default, except `crate2nixConfigFile`, for which null means no file.
    Settings of the whole build that aren't arguments of `Cargo.nix`
    (`cargoProfile`, `dotCargoConfig`, `localCratesFileset`, ...) go into
    `crate2nixConfig`, e.g. `crate2nixConfig = { cargoProfile = "dev"; }`.

    `Cargo.nix` uses `pkgs.buildRustCrate` by default. To opt in to
    crate2nix's buildRustCrate, pass `buildRustCrateForPkgs` (see below), or
    use the base config "0.16" with `embedLib = false`.

    With `manifestsOnly`, the local crates are built from `src`: it adds a
    `crate2nixConfig` module with `localCratesSrc = path: src + path` as a
    default (priority 1300, weaker than `lib.mkDefault`), also after
    `.override { crate2nixConfig = ...; }`, so that a module can still set
    `localCratesSrc`, also with `lib.mkDefault`.

    With `embedLib = false` (see `generatedCargoNix`), it passes crate2nix's
    library as `crate2nixLib`.

    The result can also be changed with `.override { ... }`.
  */
  appliedCargoNix =
    { src
    , manifestsOnly ? false
    , ...
    } @ args:
    let
      generationArgs = builtins.intersectAttrs (builtins.functionArgs generatedCargoNix) args;
      # Null arguments mean the default, except for `crate2nixConfigFile`.
      cargoNixArgs = lib.filterAttrs (name: value: value != null || name == "crate2nixConfigFile")
        (builtins.removeAttrs args internal.generationOnlyArgNames);
      generated = generatedCargoNix generationArgs;
      # A Cargo.nix that doesn't embed crate2nix's library takes it.
      crate2nixLibArgs = lib.optionalAttrs ((lib.functionArgs (import generated)) ? crate2nixLib) {
        crate2nixLib = { inherit cargoNixLib; };
      };
      cratesSrc = internal.localCratesSrcFor src;
      cargoNix =
        if manifestsOnly
        then
          internal.withCrate2nixConfigModules (import generated) [{
            _file = "appliedCargoNix with manifestsOnly";
            localCratesSrc = lib.mkOverride 1300 (path: cratesSrc + path);
          }]
        else generated;
    in
    pkgs.callPackage cargoNix (crate2nixLibArgs // cargoNixArgs);

  # crate2nix's Nix library that `Cargo.nix` embeds by default. A `Cargo.nix`
  # generated with `crate2nix generate --no-embed-lib` takes it as
  # `crate2nixLib.cargoNixLib`: pass `crate2nixLib = tools;` (this set).
  cargoNixLib = import ./crate2nix/templates/nix/crate2nix/lib.nix;

  # The `crate2nixConfig` library (`{ lib }: { ... }`), part of `cargoNixLib`.
  inherit (cargoNixLib) crate2nixConfigLib;

  # crate2nix's variant of nixpkgs' `buildRustCrate`, see
  # ./nix/build-rust-crate/README.md.
  #
  # `buildRustCrateForPkgs pkgs` is a drop-in replacement for
  # `pkgs.buildRustCrate` (that of the nixpkgs revision that it is copied
  # from, plus the changes in ./nix/build-rust-crate/patches).
  # The base config "0.16" uses it for a `Cargo.nix` that doesn't embed
  # crate2nix's library. Otherwise, pass `buildRustCrateForPkgs` to a
  # `Cargo.nix` (or to `appliedCargoNix`) to use it:
  #
  #     import ./Cargo.nix {
  #       inherit pkgs;
  #       inherit (crate2nixTools) buildRustCrateForPkgs;
  #     }
  inherit (buildRustCrateLib) buildRustCrateForPkgs;

  # The helpers for crate2nix's buildRustCrate: `buildRustCrateForPkgs`,
  # `isCrate2nixBuildRustCrate`, `supportsFeature` and `requireFeature`.
  buildRustCrateLib = import ./nix/build-rust-crate { };

  /* The files of a local crate that are part of its source by default, as a
    `lib.fileset`. Takes the same attribute set as the `localCratesFileset`
    option of `crate2nixConfig`, but only uses `src`, e.g. `{ src = ./crates/foo; }`.
  */
  inherit (cargoNix) defaultLocalCratesFileset;

  generate =
    cargoNix.internal.deprecationWarning
      "crate2nix/tools.nix: generate deprecated since 0.7. Use generatedCargoNix instead."
      generatedCargoNix;
  generated =
    cargoNix.internal.deprecationWarning
      "crate2nix/tools.nix: generated deprecated since 0.7. Use appliedCargoNix in instead."
      appliedCargoNix;

  internal = rec {
    # The crate2nix that generates.
    crate2nix = defaultCrate2nix;

    # The arguments of `generatedCargoNix`, which `appliedCargoNix` doesn't
    # pass on to `Cargo.nix`. They must not be arguments of `Cargo.nix`,
    # which the `appliedCargoNixArgs` test checks.
    generationOnlyArgNames = builtins.attrNames (builtins.functionArgs generatedCargoNix);

    # `cargoNix` (the function of a `Cargo.nix`) with `modules` before the
    # `crate2nixConfig` it is called with, also when it is called again by
    # `.override`.
    withCrate2nixConfigModules = cargoNix: modules: {
      __functionArgs = lib.functionArgs cargoNix;
      __functor = _: args: cargoNix (args // {
        crate2nixConfig = modules ++ lib.toList (args.crate2nixConfig or [ ]);
      });
    };

    # Whether `src` can be cleaned at evaluation time without building
    # anything: a path or the result of `lib.cleanSourceWith` (e.g.
    # `lib.fileset.toSource`) of a path.
    isPathSource = src:
      builtins.isPath src
      || ((src._isLibCleanSourceWith or false) && builtins.isPath src.origSrc);

    # The source that `generatedCargoNix` generates `Cargo.nix` from: `src`
    # cleaned with the default filter for local crates. Other sources (e.g.
    # derivations) are used as is, since filtering them would need them at
    # evaluation time.
    cleanGenerationSrc = src:
      if isPathSource src
      then lib.cleanSourceWith { inherit src; filter = cargoNix.internal.sourceFilter; }
      else src;

    # The `localCratesSrc` base for `appliedCargoNix` with `manifestsOnly`:
    # the path itself, so that `localCratesFileset` works, or the cleaned
    # source.
    localCratesSrcFor = src:
      if builtins.isPath src then src else cleanGenerationSrc src;

    # `default.nix` of `generatedCargoNix` with `manifestsOnly`. The local
    # crates in the output are only placeholders, so a `crate2nixConfig`
    # module must set `localCratesSrc`. Adds a module whose default for it
    # throws (with a priority that any module beats, also with
    # `lib.mkDefault`), also when called again by `.override`. Keeps the
    # function arguments of Cargo.nix for `callPackage`.
    manifestsOnlyDefaultNix = pkgs.writeText "default.nix" ''
      let
        cargoNix = import ./crate/Cargo-generated.nix;
        toList = x: if builtins.isList x then x else [ x ];
      in
      {
        __functionArgs = builtins.functionArgs cargoNix;
        __functor = _: args: cargoNix (args // {
          crate2nixConfig = [
            ({ lib, ... }: {
              _file = "generatedCargoNix with manifestsOnly";
              localCratesSrc = lib.mkOverride 1400 (path: throw (
                "This Cargo.nix was generated by generatedCargoNix with manifestsOnly = true, "
                + "so it doesn't contain the sources of the local crates. "
                + "Set localCratesSrc = path: src + path in a crate2nixConfig module, or use appliedCargoNix."
              ));
            })
          ] ++ toList (args.crate2nixConfig or [ ]);
        });
      }
    '';

    # File names relevant for `crate2nix generate`, wherever they are.
    generationInputNames = [
      "Cargo.toml"
      "Cargo.lock"
      "crate2nix-generate.json"
      # The deprecated name of crate2nix-generate.json.
      "crate2nix.json"
      "crate-hashes.json"
      "registry-hashes.json"
    ];

    # Splits a relative path ("./a/b", "a/b", ".") into its segments.
    pathSegments = path: lib.filter (s: s != "" && s != ".") (lib.splitString "/" path);

    # Whether `segments`, relative to a crate directory, are a target root
    # that cargo discovers automatically (or a file next to it).
    isConventionalTargetFile = segments:
      segments == [ "build.rs" ]
      || segments == [ "src" "lib.rs" ]
      || segments == [ "src" "main.rs" ]
      || (lib.length segments > 2 && lib.take 2 segments == [ "src" "bin" ])
      || (lib.length segments > 1
      && builtins.elem (builtins.head segments) [ "examples" "tests" "benches" ]);

    /*
      The input of `generatedCargoNix` with `manifestsOnly`, for `src`, a path
      or a cleaned source of a path. Returns `{ src; placeholders; }`:

      * `src`: a `lib.fileset.toSource` with every Cargo.toml and Cargo.lock,
        crate2nix-generate.json (or crate2nix.json), crate-hashes.json and
        registry-hashes.json, the
        crate2nix-sources directories, .cargo/config(.toml) files, and
        crate2nix-config.nix and the files of `Nix` sources in
        crate2nix-generate.json (or crate2nix.json) at the root,
      * `placeholders`: the files, relative to `src`, to create as empty
        files, so that `cargo metadata` finds the same targets and files:
        the `.rs` files that cargo discovers as targets (src/lib.rs,
        src/main.rs, build.rs, src/bin, examples, tests, benches), the
        paths of targets, build scripts, readme and license-file declared in
        Cargo.toml, and default readme files.

      Only file names and manifests are read, so the result doesn't depend
      on the contents of other files.
    */
    # `extraFiles`: more files, relative to `src`.
    manifestsOnlySrc = { src, cargoToml ? "Cargo.toml", extraFiles ? [ ] }:
      let
        root = if builtins.isPath src then src else src.origSrc;
        all = lib.fileset.fromSource src;
        filesNamed = names:
          lib.fileset.intersection all (lib.fileset.fileFilter (file: builtins.elem file.name names) root);
        relative = path:
          let r = lib.path.removePrefix root path;
          in if r == "./." then "" else lib.removePrefix "./" r;

        cargoConfigs = lib.filter
          (path: baseNameOf (dirOf path) == ".cargo")
          (lib.fileset.toList (filesNamed [ "config" "config.toml" ]));
        sourcesDirs = lib.unique [
          (root + "/crate2nix-sources")
          (dirOf (root + "/${cargoToml}") + "/crate2nix-sources")
        ];
        # Files next to the generated Cargo.nix that it reads:
        # crate2nix-config.nix and the files of `Nix` sources in
        # crate2nix-generate.json (or in crate2nix.json, its deprecated name).
        crate2nixJson =
          if builtins.pathExists (root + "/crate2nix-generate.json")
          then root + "/crate2nix-generate.json"
          else root + "/crate2nix.json";
        nixSourceFiles = lib.optionals (builtins.pathExists crate2nixJson) (
          lib.concatMap
            (source: lib.optional (source.type or null == "Nix") (source.import or source.package or null))
            (builtins.attrValues ((builtins.fromJSON (builtins.readFile crate2nixJson)).sources or { }))
        );
        generatedFileInputs =
          map (path: root + "/${path}")
            ([ "crate2nix-config.nix" ] ++ extraFiles ++ lib.filter builtins.isString nixSourceFiles);
        fileset = lib.fileset.unions (
          [ (filesNamed generationInputNames) ]
          ++ cargoConfigs
          ++ map (path: lib.fileset.intersection all (lib.fileset.maybeMissing path))
            (sourcesDirs ++ generatedFileInputs)
        );

        # The directories (relative to root, "" for root) with a Cargo.toml.
        cargoTomls = lib.fileset.toList (filesNamed [ "Cargo.toml" ]);
        crateDirs = map (path: relative (dirOf path)) cargoTomls;
        isCrateDir = lib.genAttrs crateDirs (_: true);

        # .rs files that are conventional targets of a crate.
        rsFiles = map relative
          (lib.fileset.toList
            (lib.fileset.intersection all (lib.fileset.fileFilter (file: file.hasExt "rs") root)));
        isTargetFile = file:
          let
            segments = pathSegments file;
          in
          lib.any
            (i: isCrateDir ? ${lib.concatStringsSep "/" (lib.take i segments)}
              && isConventionalTargetFile (lib.drop i segments))
            (lib.range 0 (lib.length segments - 1));

        # Files declared in a Cargo.toml (relative to its directory `dir`).
        declaredFiles = dir: manifest:
          let
            package = manifest.package or { };
            workspacePackage = manifest.workspace.package or { };
            targetPaths = kind: map (target: target.path or null) (manifest.${kind} or [ ]);
            readme = value:
              if value == true then "README.md"
              else if builtins.isString value then value
              else null;
            build = value:
              if builtins.isString value then [ value ]
              else if builtins.isList value then value
              else [ ];
          in
          map (path: if path == null then null else normalizeRelativePath "${dir}/${path}") (
            [
              (manifest.lib.path or null)
              (readme (package.readme or null))
              (package.license-file or null)
              (readme (workspacePackage.readme or null))
              (workspacePackage.license-file or null)
            ]
            ++ build (package.build or null)
            ++ lib.concatMap targetPaths [ "bin" "example" "test" "bench" ]
            ++ [ "README.md" "README.txt" "README" ]
          );
        manifestFiles = lib.concatMap
          (path: declaredFiles (relative (dirOf path)) (builtins.fromTOML (builtins.readFile path)))
          cargoTomls;
        existing = path:
          path != null && path != ""
          && lib.fileset.toList (lib.fileset.intersection all (lib.fileset.maybeMissing (root + "/${path}"))) != [ ];
      in
      {
        src = lib.fileset.toSource { inherit root fileset; };
        placeholders = lib.unique (
          lib.filter isTargetFile rsFiles
          ++ lib.filter existing manifestFiles
        );
      };

    # Whether any value in a (parsed TOML) structure has `workspace = true`,
    # i.e. whether a Cargo.toml inherits anything from its workspace.
    hasWorkspaceTrue = value:
      if builtins.isAttrs value then
        ((value.workspace or false) == true)
        || lib.any hasWorkspaceTrue (builtins.attrValues value)
      else if builtins.isList value then
        lib.any hasWorkspaceTrue value
      else
        false;

    # Joins a relative path prefix and a path. Absolute paths are kept.
    rebasePath = prefix: path:
      if prefix == "" || lib.hasPrefix "/" path then path else "${prefix}/${path}";

    # Resolve a single dependency that may use workspace inheritance
    # (`dep = { workspace = true, ... }`) like cargo does, see
    # https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html#inheriting-a-dependency-from-a-workspace
    #
    # * Everything is inherited from `workspace.dependencies.<name>`.
    #   A `path` there is relative to the workspace root, so it is rebased
    #   with `pathToWorkspaceRoot` (relative path from the member to the root).
    # * `features` are additive: the member's features are added to the
    #   workspace ones.
    # * `optional` (and other keys) come from the member.
    # * `default-features = true` in the member re-enables default features
    #   which the workspace disabled. `default-features = false` in the
    #   member cannot disable default features that the workspace enables.
    resolveDependencyWith = { pathToWorkspaceRoot ? "" }: workspaceDeps: name: dep:
      if builtins.isAttrs dep && (dep.workspace or false) == true then
        let
          baseDep = workspaceDeps.${name}
            or (throw "Workspace dependency ${name} not found in workspace.dependencies");
          baseDepAttrs =
            if builtins.isString baseDep then { version = baseDep; } else baseDep;
          defaultFeatures = attrs: attrs.default-features or attrs.default_features or null;
          baseDefaultFeatures = defaultFeatures baseDepAttrs;
          memberDefaultFeatures = defaultFeatures dep;
          features = (baseDepAttrs.features or [ ]) ++ (dep.features or [ ]);
          # Besides `features` and `default-features`, a member may only set
          # these keys; cargo ignores (and warns about) any others.
          memberOverrides = lib.filterAttrs (n: _: builtins.elem n [ "optional" "public" ]) dep;
        in
        builtins.removeAttrs baseDepAttrs [ "default-features" "default_features" ]
        // lib.optionalAttrs (baseDepAttrs ? path) {
          path = rebasePath pathToWorkspaceRoot baseDepAttrs.path;
        }
        // lib.optionalAttrs (features != [ ]) { inherit features; }
        // lib.optionalAttrs (baseDefaultFeatures != null) {
          default-features = baseDefaultFeatures || memberDefaultFeatures == true;
        }
        // memberOverrides
      else
        dep;

    resolveDependency = resolveDependencyWith { };

    # Resolve workspace inheritance in a parsed Cargo.toml (`cargoToml`)
    # given the parsed Cargo.toml of its workspace root
    # (`workspaceCargoToml`). Mirrors what `cargo package`/`cargo vendor` do
    # when they normalize a manifest so that it can be used standalone.
    #
    # `pathToWorkspaceRoot` is the relative path from the crate directory to
    # the workspace root directory, e.g. "../.." for a crate in "crates/foo".
    # It is used to rebase inherited paths (`path` dependencies, `readme`,
    # `license-file`).
    resolveWorkspaceInheritanceWith = { pathToWorkspaceRoot ? "" }: cargoToml: workspaceCargoToml:
      let
        workspaceDeps = workspaceCargoToml.workspace.dependencies or { };
        workspacePackage = workspaceCargoToml.workspace.package or { };

        resolveDeps = deps:
          lib.mapAttrs (resolveDependencyWith { inherit pathToWorkspaceRoot; } workspaceDeps) deps;

        isInherited = value: builtins.isAttrs value && (value.workspace or false) == true;

        resolvePackageField = field: value:
          if isInherited value then
            let
              inherited = workspacePackage.${field}
                or (throw "Workspace package.${field} not found in workspace.package");
            in
            if builtins.elem field [ "readme" "license-file" ] && builtins.isString inherited
            then rebasePath pathToWorkspaceRoot inherited
            else inherited
          else
            value;

        resolveDepTables = cfg:
          lib.mapAttrs
            (key: value:
              if builtins.elem key [ "dependencies" "dev-dependencies" "dev_dependencies" "build-dependencies" "build_dependencies" ]
              then resolveDeps value
              else value)
            cfg;
      in
      # The manifest is standalone after the resolution: like `cargo package`,
        # drop the workspace table (if the crate is the workspace root) and
        # the pointer to the workspace root.
      (resolveDepTables (builtins.removeAttrs cargoToml [ "workspace" ]))
      // {
        package = lib.mapAttrs resolvePackageField
          (builtins.removeAttrs (cargoToml.package or { }) [ "workspace" ]);
      }
      // lib.optionalAttrs (cargoToml ? lints && isInherited cargoToml.lints) {
        lints = workspaceCargoToml.workspace.lints
          or (throw "Workspace lints not found in workspace.lints");
      }
      // lib.optionalAttrs (cargoToml ? target) {
        target = lib.mapAttrs (_: resolveDepTables) cargoToml.target;
      };

    resolveWorkspaceInheritance = resolveWorkspaceInheritanceWith { };

    # Normalizes a relative path by resolving "." and ".." segments, e.g.
    # "a/b/../c/." -> "a/c". Returns null if the path escapes its root.
    normalizeRelativePath = path:
      let
        segments = lib.filter (s: s != "" && s != ".") (lib.splitString "/" path);
        step = acc: segment:
          if acc == null then null
          else if segment == ".." then
            (if acc == [ ] then null else lib.init acc)
          else acc ++ [ segment ];
        result = builtins.foldl' step [ ] segments;
      in
      if result == null then null else lib.concatStringsSep "/" result;

    # Finds the workspace root of the crate in directory `crateDir` (relative
    # to `src`, "" for the root of `src`), like cargo does: either the
    # explicit `package.workspace` path or the closest directory, starting
    # with the crate directory itself, whose Cargo.toml has a `[workspace]`
    # table. Only directories within `src` are considered.
    #
    # Returns `{ dir; pathToWorkspaceRoot; cargoToml; }` or null.
    findWorkspaceRoot = src: crateDir: crateCargoToml:
      let
        crateSegments = lib.filter (s: s != "") (lib.splitString "/" crateDir);
        readCargoToml = dir:
          let path = if dir == "" then "${src}/Cargo.toml" else "${src}/${dir}/Cargo.toml";
          in if builtins.pathExists path then builtins.fromTOML (builtins.readFile path) else null;
        mkRoot = dir: pathToWorkspaceRoot:
          let cargoToml = if dir == null then null else readCargoToml dir;
          in
          if cargoToml != null && cargoToml ? workspace
          then { inherit dir pathToWorkspaceRoot cargoToml; }
          else null;
        explicitRoot = crateCargoToml.package.workspace or null;
        # Candidate directories, from the crate directory up to `src`.
        candidates = builtins.genList
          (i: {
            dir = lib.concatStringsSep "/" (lib.take (lib.length crateSegments - i) crateSegments);
            pathToWorkspaceRoot = lib.concatStringsSep "/" (builtins.genList (_: "..") i);
          })
          (lib.length crateSegments + 1);
        found = lib.findFirst (c: mkRoot c.dir c.pathToWorkspaceRoot != null) null candidates;
      in
      if builtins.isString explicitRoot then
        mkRoot (normalizeRelativePath "${crateDir}/${explicitRoot}") explicitRoot
      else if found != null then
        mkRoot found.dir found.pathToWorkspaceRoot
      else
        null;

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
              # The sources of crate2nix-generate.json (or of crate2nix.json,
              # its deprecated name), for their `subdirectory`.
              generateJson = lib.findFirst builtins.pathExists null [
                (crateDir + "/crate2nix-generate.json")
                (crateDir + "/crate2nix.json")
              ];
              sources =
                if generateJson == null then { }
                else (builtins.fromJSON (builtins.readFile generateJson)).sources or { };
              # The Cargo.lock of the workspace of a source's crate in its
              # `subdirectory`: in that directory or above it in the source.
              toLockFile = subdir:
                let
                  sourceDir = crateDir + "/crate2nix-sources/${subdir}";
                  subdirectory = lib.removeSuffix "/" (
                    let value = sources.${subdir}.subdirectory or null; in
                    if value == null then "" else value
                  );
                  segments = lib.filter (s: s != "" && s != ".") (lib.splitString "/" subdirectory);
                  candidates = builtins.genList
                    (n: lib.concatMapStrings (s: "/${s}") (lib.take (builtins.length segments - n) segments))
                    (builtins.length segments);
                in
                lib.findFirst builtins.pathExists (sourceDir + "/Cargo.lock")
                  (map (dir: sourceDir + "${dir}/Cargo.lock") candidates);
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
        # Path concatenation, not string interpolation, which would copy the
        # whole directory to the store.
        hashesFiles = builtins.map
          (cargoLock: dirOf cargoLock + "/crate-hashes.json")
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

              # Git dependencies may inherit package fields and dependencies
              # from their workspace (`version.workspace = true`, ...). The
              # vendored crate is copied without its workspace root, so,
              # like `cargo vendor`, we write a standalone Cargo.toml with all
              # inherited values resolved.
              crateCargoTomlParsed = builtins.fromTOML (builtins.readFile packageCargoToml);
              crateDir = lib.removeSuffix "/" (lib.removePrefix "${src}/" pathToExtract);
              workspaceRoot = findWorkspaceRoot src crateDir crateCargoTomlParsed;
              usesWorkspaceInheritance =
                hasWorkspaceTrue crateCargoTomlParsed && workspaceRoot != null;
              resolvedCargoTomlFile =
                (pkgs.formats.toml { }).generate "${name}-Cargo.toml"
                  (resolveWorkspaceInheritanceWith
                    { inherit (workspaceRoot) pathToWorkspaceRoot; }
                    crateCargoTomlParsed
                    workspaceRoot.cargoToml);
            in
            pkgs.runCommand (lib.removeSuffix ".tar.gz" src.name) { }
              ''
                mkdir -p $out
                cp -apR ${pathToExtract}/* $out
                ${lib.optionalString usesWorkspaceInheritance ''
                  mv $out/Cargo.toml $out/Cargo.toml.orig
                  cp ${resolvedCargoTomlFile} $out/Cargo.toml
                ''}
                echo '{"package":null,"files":{}}' > $out/.cargo-checksum.json
                # The directory of the crate in the repository, for
                # `workspace_member` in Cargo.nix, as crate2nix finds it in
                # a checkout of cargo (see `vendored_git_subdirectory` in
                # crate2nix/src/resolve.rs).
                echo ${lib.escapeShellArg (if crateDir == "" then "." else crateDir)} > $out/.crate2nix-git-subdirectory
              '';

        };
      };
  };
}
