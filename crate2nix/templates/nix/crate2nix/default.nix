{
  pkgs,
  fetchurl,
  lib,
  stdenv,
  buildRustCrateForPkgs ? pkgs: pkgs.buildRustCrate,
  defaultCrateOverrides,
  strictDeprecation ? true,
  crates ? { },
  rootFeatures ? [ ],
  featureUnification ? "package",
  workspaceMemberIds ? [ ],
  # The feature options of `cargo metadata` when Cargo.nix was generated,
  # e.g. `[ "--all-features" ]`; only passed with featureUnification =
  # "metadata", for its errors.
  cargoMetadataFeatureOptions ? null,
  targetFeatures ? [ ],
  extraTargetFlags ? { },
  release ? true,
  cargoProfile ? null,
  testCargoProfile ? null,
  benchCargoProfile ? "bench",
  cargoProfiles ? { },
  applyCargoProfiles ? null,
  cargoProfileDefaults ? false,
  # In Cargo.nix, generated from Cargo.toml: the settings that Cargo.toml
  # sets, `inherits` resolved. Here no `[profile.*]` sections.
  profilesFromCargoToml ? {
    dev = { };
    release = { };
    test.inherits = "dev";
    bench.inherits = "release";
  },
  resolverVersion ? "1",
  localCratesFileset ? null,
  dotCargoConfig ? null,
  # The directories to read `.cargo/config.toml` from, innermost first.
  dotCargoConfigDirs ? [ ],
  # `cargoNix` (cargo-nix.nix) passes this and `crate2nixConfigLib`; the
  # defaults don't depend on where this file is, also when it is embedded
  # into a Cargo.nix.
  dotCargoConfigLib ? throw "crate2nix: cargoNixInternal needs dotCargoConfigLib (cargo-config.nix)",
  # The modules of `crate2nixConfig` (in Cargo.nix: of `crate2nixConfigFile`,
  # then of the `crate2nixConfig` argument).
  crate2nixConfigModules ? [ ],
  # Whether there are modules of users, see `usesCrate2nixConfig`. In
  # Cargo.nix, `crate2nixConfigModules` also has the module that sets the
  # argument options from the arguments.
  crate2nixConfigUsed ? crate2nixConfigModules != [ ],
  # The evaluation of `crate2nixConfigModules` for `pkgs`, if Cargo.nix
  # already has it.
  crate2nixConfigTargetEvaluation ? null,
  crate2nixConfigLib ? throw "crate2nix: cargoNixInternal needs crate2nixConfigLib (config.nix)",
}:
rec {
  /*
    Whether features are resolved separately for crates built for the build
    platform (build dependencies, proc-macros and everything they depend on),
    as cargo's feature resolver "2" and later do. With resolver "1", every
    crate has one feature set for all its uses, and so it has with
    featureUnification = "metadata" (`cargo metadata` doesn't split them).
  */
  splitHostFeatures =
    assert (builtins.isString resolverVersion);
    resolverVersion != "1" && featureUnification != "metadata";

  /*
    rustc's `target_env` for a nixpkgs platform, e.g. "gnu" for
    x86_64-unknown-linux-gnu, "musl" for x86_64-unknown-linux-musl, "p1" for
    wasm32-wasip1 and "" for aarch64-apple-darwin.

    nixpkgs provides it as `rust.platform.env` since
    https://github.com/NixOS/nixpkgs/pull/531986. For older nixpkgs, derive it
    from the parsed ABI. That covers the common targets but not every entry of
    rustc's table (e.g. Apple "sim"/"macabi" targets give ""), and for triples
    that are not rustc targets it may differ from newer nixpkgs, which gives
    "" for anything not in rustc's table.

    Keep in sync with `rustTargetEnv` in lib/build-from-json.nix.
  */
  rustTargetEnv =
    platform:
    platform.rust.platform.env or (
      let
        wasiVersion = builtins.match ".*-wasi(p[0-9]+)(-.*)?" (platform.rust.rustcTarget or "");
      in
      if platform.isGnu then
        "gnu"
      else if platform.isMusl then
        "musl"
      else if platform.isUClibc then
        "uclibc"
      else if platform.parsed.abi.name == "msvc" then
        "msvc"
      else if wasiVersion != null then
        builtins.head wasiVersion
      else
        ""
    );

  /*
    Target (platform) data for conditional dependencies.
    This corresponds roughly to what buildRustCrate is setting.
  */
  makeDefaultTarget =
    platform:
    {
      name = platform.rust.rustcTarget;

      unix = platform.isUnix;
      windows = platform.isWindows;
      fuchsia = true;
      test = false;

      arch = rustTargetArch platform.rust.platform.arch;
      inherit (platform.rust.platform)
        os
        vendor
        ;
      family = platform.rust.platform.target-family;
      env = rustTargetEnv platform;
      endian = if platform.parsed.cpu.significantByte.name == "littleEndian" then "little" else "big";
      pointer_width = toString platform.parsed.cpu.bits;
      has_atomic = targetHasAtomic platform;
      debug_assertions = false;
    }
    // extraTargetFlags;

  /*
    The values of `target_has_atomic` that rustc sets for the platform, e.g.
    [ "8" "16" "32" "64" "ptr" ] for x86_64-linux.

    nixpkgs does not know rustc's atomic widths, so unless the platform uses
    a custom target spec (`max-atomic-width`, `target-pointer-width`,
    `atomic-cas`), they are approximated from the
    CPU. Pass `extraTargetFlags.has_atomic` to correct them for an unusual
    target (compare with `rustc --print cfg --target <target>`).
  */
  targetHasAtomic =
    platform:
    let
      cpu = platform.parsed.cpu;
      spec = platform.rust.platform or { };
      # Only a custom target spec has these; nixpkgs' default
      # `rust.platform` has just arch, env, os, target-family and vendor.
      customSpec = spec ? "max-atomic-width" || spec ? "target-pointer-width";
      bits =
        if spec ? "target-pointer-width" then
          lib.toInt (toString spec."target-pointer-width")
        else
          cpu.bits;
      rustcTarget = platform.rust.rustcTarget or "";
      # The CPU part of the rust target, e.g. "thumbv7m" or "riscv32imc".
      targetCpu = builtins.head (lib.splitString "-" rustcTarget);
      armVersion =
        let
          m = builtins.match "(arm|thumb)v([0-9]+).*" targetCpu;
        in
        if m != null then
          lib.toInt (builtins.elemAt m 1)
        else if cpu ? version then
          lib.toInt cpu.version
        else
          6;
      bareMetal = platform.parsed.kernel.name == "none";
      riscvExtensions = lib.removePrefix "riscv${toString bits}" targetCpu;
      maxWidth =
        if !(spec."atomic-cas" or true) then
          0
        # Like rustc, default to the pointer width.
        else if customSpec then
          spec."max-atomic-width" or bits
        else if cpu.family == "x86" then
          (if bits == 64 && (platform.isDarwin || platform.isWindows) then 128 else 64)
        else if cpu.family == "arm" then
          (
            if bits == 64 then
              128
            else if lib.hasPrefix "thumbv6m" targetCpu then
              0
            else if
              lib.any (p: lib.hasPrefix p targetCpu) [
                "thumbv7m"
                "thumbv7em"
                "thumbv8m"
              ]
            then
              32
            else if armVersion < 6 then
              (if bareMetal then 0 else 32)
            else
              64
          )
        else if cpu.family == "riscv" then
          (
            if
              riscvExtensions == "" || lib.hasPrefix "g" riscvExtensions || lib.hasInfix "a" riscvExtensions
            then
              bits
            else
              0
          )
        else if cpu.family == "wasm" then
          64
        else if cpu.family == "s390" then
          (if bits == 64 then 128 else 32)
        else if
          builtins.elem cpu.family [
            "avr"
            "msp430"
          ]
        then
          0
        else
          bits;
      minWidth = spec."min-atomic-width" or 8;
      widths = builtins.filter (w: w >= minWidth && w <= maxWidth) [
        8
        16
        32
        64
        128
      ];
    in
    map toString widths ++ lib.optional (builtins.elem bits widths) "ptr";

  /*
    Maps nixpkgs' `rust.platform.arch` to rustc's `target_arch`.

    nixpkgs uses the CPU name for some CPUs where rustc uses the
    architecture family, e.g. "i686" where rustc says "x86".

    Keep in sync with `rustTargetArch` in `lib/build-from-json.nix`.
  */
  rustTargetArch =
    arch:
    if
      builtins.elem arch [
        "i386"
        "i486"
        "i586"
        "i686"
      ]
    then
      "x86"
    else
      {
        aarch64_be = "aarch64";
        mipsel = "mips";
        powerpcle = "powerpc";
      }
      .${arch} or arch;

  registryUrl =
    {
      registries,
      url,
      crate,
      version,
      sha256,
    }:
    let
      dl = registries.${url}.dl;
      tmpl = [
        "{crate}"
        "{version}"
        "{prefix}"
        "{lowerprefix}"
        "{sha256-checksum}"
      ];
    in
    with lib.strings;
    if lib.lists.any (i: hasInfix "{}" dl) tmpl then
      let
        prefix =
          if builtins.stringLength crate == 1 then
            "1"
          else if builtins.stringLength crate == 2 then
            "2"
          else
            "${builtins.substring 0 2 crate}/${builtins.substring 2 (builtins.stringLength crate - 2) crate}";
      in
      builtins.replaceStrings tmpl [
        crate
        version
        prefix
        (lib.strings.toLower prefix)
        sha256
      ]
    else
      "${dl}/${crate}/${version}/download";

  # Filters common temp files and build files: the default filter for the
  # sources of local crates.
  sourceFilter =
    name: type:
    let
      baseName = builtins.baseNameOf (builtins.toString name);
    in
    !(
      # Filter out git
      baseName == ".gitignore"
      || (type == "directory" && baseName == ".git")

      # Filter out build results
      || (
        type == "directory"
        && (
          baseName == "target"
          || baseName == "_site"
          || baseName == ".sass-cache"
          || baseName == ".jekyll-metadata"
          || baseName == "build-artifacts"
        )
      )

      # Filter out nix-build result symlinks
      || (type == "symlink" && lib.hasPrefix "result" baseName)

      # Filter out the project file for rust-analyzer: `nix build
      # rustProjectJson -o rust-project.json` would change the sources
      || baseName == "rust-project.json"

      # Filter out IDE config
      || (type == "directory" && (baseName == ".idea" || baseName == ".vscode"))
      || lib.hasSuffix ".iml" baseName

      # Filter out nix build files
      || baseName == "Cargo.nix"

      # Filter out editor backup / swap files.
      || lib.hasSuffix "~" baseName
      || builtins.match "^\\.sw[a-z]$$" baseName != null
      || builtins.match "^\\..*\\.sw[a-z]$$" baseName != null
      || lib.hasSuffix ".tmp" baseName
      || lib.hasSuffix ".bak" baseName
      || baseName == "tests.nix"
    );

  /*
    The default filter for the source of a local crate: `sourceFilter`, and
    without the directories of the local crates nested in its directory,
    which are built from their own sources, like `cargo package` leaves out
    subdirectories with a `Cargo.toml`.

    Takes the same attribute set as the `localCratesFileset` option of
    crate2nixConfig, but only uses `src` and `nestedCrates`: the directories
    of the nested crates relative to `src`, with a leading "/", e.g.
    `[ "/pallets/foo" ]` (none with `skipNestedCrates = false`). Without
    nested crates, it is `sourceFilter`, so that the source stays the same.
  */
  localCrateSourceFilter =
    {
      src,
      nestedCrates ? [ ],
      ...
    }:
    if nestedCrates == [ ] then
      sourceFilter
    else
      let
        # The paths that the filter gets start with the original source,
        # also if `src` is already filtered.
        root = toString (src.origSrc or src);
        nested = lib.genAttrs nestedCrates (_: true);
      in
      name: type:
      sourceFilter name type
      && !(type == "directory" && nested ? ${lib.removePrefix root (toString name)});

  /*
    The files of a local crate that are part of its source by default, as a
    `lib.fileset`: all files in `src` except for those removed by
    `localCrateSourceFilter` (version control, build results, editor files,
    nested crates, ...).

    Takes the same attribute set as the `localCratesFileset` option of
    crate2nixConfig, but only uses `src`, which must be a path, and
    `nestedCrates` (see `localCrateSourceFilter`), which defaults to none.
  */
  defaultLocalCratesFileset =
    { src, ... }@crate:
    lib.fileset.fromSource (
      lib.cleanSourceWith {
        inherit src;
        filter = localCrateSourceFilter crate;
      }
    );

  /*
    The source of the local crate with config `crateConfig` built with
    `features`, as selected by `localCratesFileset`.
  */
  filesetLocalCrateSrc =
    {
      crateConfig,
      packageId,
      features,
    }:
    let
      crate = crateConfig.localCrate // {
        inherit packageId features;
        inherit (crateConfig) crateName version;
      };
    in
    lib.fileset.toSource {
      root = crate.src;
      fileset = localCratesFileset crate;
    };

  # Whether the `buildRustCrate` that built `drv`, a crate derivation, supports
  # the crate2nix-specific `feature` (see requireBuildRustCrateFeature).
  buildRustCrateSupports =
    feature: drv:
    let
      marker = drv.crate2nix or { };
    in
    (marker.builder or null) == "crate2nix" && builtins.elem feature (marker.features or [ ]);

  /*
    Returns `drv`, a crate derivation, if the `buildRustCrate` that built it
    supports the crate2nix-specific `feature`, and fails with an explanation
    otherwise.

    The same check as `requireFeature` in crate2nix's nix/build-rust-crate,
    which a `Cargo.nix` can't import: crate2nix's `buildRustCrate` marks the
    derivations that it builds with `passthru.crate2nix`.
  */
  requireBuildRustCrateFeature =
    what: feature: drv:
    let
      marker = drv.crate2nix or { };
      isCrate2nix = (marker.builder or null) == "crate2nix";
    in
    if isCrate2nix && builtins.elem feature (marker.features or [ ]) then
      drv
    else
      throw ''
        crate2nix: ${what} needs crate2nix's buildRustCrate, but ${
          if isCrate2nix then
            "this version of it does not support it"
          else
            "`buildRustCrateForPkgs` returns a different one, e.g. `pkgs.buildRustCrate`"
        }.
        Use crate2nix's, e.g. by passing
          buildRustCrateForPkgs = crate2nix.tools.''${system}.buildRustCrateForPkgs;
        to your Cargo.nix. See
        https://nix-community.github.io/crate2nix/30_building/90_build_rust_crate/
      '';

  /*
    The kinds of tests that `runTests` selects, as the kinds in `tests.json`
    ("lib", "bin", "test"), and "doc" for the documentation tests.

    `runTests` is `true` (the same as `[ "lib" "bins" "integration" ]`),
    `false` or a list of the kinds "lib", "bins", "integration" and "doc",
    like cargo's `--lib`, `--bins`, `--test '*'` and `--doc`, and named as
    the kinds of crate2nixConfig's `test.run`.
  */
  selectedTestKinds =
    runTests:
    let
      kinds = testRunKinds;
      expected = ''"lib", "bins", "integration" or "doc"'';
      describe = kind: if builtins.isString kind then ''"${kind}"'' else "a ${builtins.typeOf kind}";
      kindOf =
        kind:
        if builtins.isString kind && kinds ? ${kind} then
          kinds.${kind}
        else if kind == "tests" then
          throw ''crate2nix: runTests: the kind of the integration tests is "integration" (as in crate2nixConfig's `test.run`), not "tests"''
        else
          throw "crate2nix: runTests: unknown kind of tests ${describe kind}, expected ${expected}";
    in
    if runTests == true then
      [
        "lib"
        "bin"
        "test"
      ]
    else if runTests == false then
      [ ]
    else if builtins.isList runTests then
      let
        # Checked with deepSeq below, so that unknown kinds fail also if the
        # tests never run (when cross-compiling).
        selected = map kindOf runTests;
        # In a fixed order, so that the same kinds give the same list.
        ordered = lib.filter (kind: lib.elem kind selected) [
          "lib"
          "bin"
          "test"
          "doc"
        ];
      in
      builtins.deepSeq selected ordered
    else
      throw "crate2nix: runTests must be true, false or a list of ${expected}, not ${describe runTests}";

  /*
    The test build of a crate: `testCrate` built with `buildTests = true`,
    which puts all its test executables into `tests/`, plus `tests.json`,
    which records the target name and kind of each of them:

      { "<file name in tests/>": { "name": "<target name>", "kind": "lib" | "bin" | "test" }, ... }

    The executables are named `<target name>-<hash>`, like cargo names them;
    the hash depends on the crate's build, the kind and the name. The
    library's executable keeps the name that buildRustCrate gives it,
    `<lib name>-<metadata hash>`. The binaries are those that buildRustCrate
    built for `CARGO_BIN_EXE_<name>` (in nixpkgs that has it), otherwise
    those of `crateConfig` (`crateBin`) or, without `crateBin`, those that
    buildRustCrate detects. Everything else in `tests/` is an integration
    test. An integration test with the name of a binary fails the build,
    since buildRustCrate would write the test executables of both to the
    same file.

    With `doctests`, it also has the `doctest` output of crate2nix's
    buildRustCrate (`buildDoctests`) for running the documentation tests.

    With `testKinds` (a list of "lib", "bin" and "test", as in tests.json),
    crate2nix's buildRustCrate builds only the test executables of these
    kinds and what they need (its `testKinds`); other builders build all of
    them. `null` builds all of them.

    The integration tests with `harness = false` in `crateConfig` are
    programs of their own (see `testsWithoutHarnessArgs`).

    With `manifestDirInStore` (see `testManifestDirInStore`), the test
    executables are compiled with `CARGO_MANIFEST_DIR` set to the crate's
    directory in its source in the store rather than in the build directory,
    after the build script ran (which sees the build directory, as with
    cargo): `env!("CARGO_MANIFEST_DIR")` then names a directory that still
    exists when the tests run in another derivation (see `testRun`).
  */
  crateTestBuild =
    {
      testCrate,
      crateConfig ? { },
      doctests ? false,
      testKinds ? null,
      manifestDirInStore ? false,
    }:
    let
      passTestKinds = testKinds != null && buildRustCrateSupports "testKinds" testCrate;
    in
    (testCrate.override (
      _:
      {
        buildTests = true;
      }
      // lib.optionalAttrs doctests {
        buildDoctests = true;
      }
      // lib.optionalAttrs passTestKinds {
        inherit testKinds;
      }
      // testsWithoutHarnessArgs { inherit testCrate crateConfig; }
    )).overrideAttrs
      (
        old:
        let
          libCrateName = lib.replaceStrings [ "-" ] [ "_" ] (old.libName or old.crateName);
          libTest = "${libCrateName}-${old.metadata}";
          exe = testCrate.stdenv.hostPlatform.extensions.executable or "";
          crateFeatures = old.crateFeatures or [ ];
          # As in buildRustCrate: binaries whose required features are not
          # enabled are not built.
          builtBins = lib.filter (
            bin:
            !(bin ? name && bin.name == ",")
            && lib.all (f: lib.elem f crateFeatures) (bin.requiredFeatures or [ ])
          ) crateConfig.crateBin;
          configuredBins =
            if crateConfig ? crateBin then
              lib.concatMapStrings (
                bin: "crate2nixAddBin ${lib.escapeShellArg (bin.name or old.crateName)}\n"
              ) builtBins
            else
              ''
                if [ -e src/main.rs ]; then
                  crate2nixAddBin ${lib.escapeShellArg old.crateName}
                fi
                for i in src/bin/*.rs; do
                  [ -e "$i" ] || continue
                  crate2nixAddBin "$(basename "$i" .rs)"
                done
              '';
          # With `testKinds`, crate2nix's buildRustCrate builds
          # target/cargo-bin-exe only for integration tests, and records the
          # binaries whose tests it built in target/test-bins, also with crate
          # overrides.
          testBinsFromBuild = lib.optionalString passTestKinds ''
            elif [ -e target/test-bins ]; then
              while IFS= read -r bin; do
                [ -z "$bin" ] || crate2nixAddBin "$bin"
              done <target/test-bins
          '';
          # The crate's directory in its source: buildRustCrate changes into
          # `workspace_member`, or finds the directory at build time if it is
          # `null`.
          member = old.workspace_member or ".";
          manifestDir = "${old.src}${lib.optionalString (member != ".") "/${member}"}";
        in
        lib.optionalAttrs (manifestDirInStore && member != null) {
          # After the build script and the crate's own `postConfigure`.
          postConfigure = (old.postConfigure or "") + ''

            # crate2nix: compile the tests with the crate's directory in the
            # store, which exists when they run (`env!("CARGO_MANIFEST_DIR")`).
            export CARGO_MANIFEST_DIR=${lib.escapeShellArg manifestDir}
          '';
        }
        // {
          nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.buildPackages.jq ];
          # On a line of its own, also if the crate's postInstall doesn't end
          # with a newline.
          postInstall =
            (old.postInstall or "")
            + "\n"
            + ''
              # crate2nix: record the kind of each test executable in tests.json.

              # The binaries, by name and by their name with `_` for `-`, as
              # rustc names the test executable before buildRustCrate renames it.
              crate2nixExe=${lib.escapeShellArg exe}
              declare -A crate2nixBins=() crate2nixBinsByCrateName=()
              crate2nixAddBin() {
                local bin=''${1%"$crate2nixExe"}
                crate2nixBins[$bin]=1
                crate2nixBinsByCrateName[''${bin//-/_}]=$bin
              }
              if [ -d target/cargo-bin-exe ]; then
                # The binaries that buildRustCrate built, also with crate overrides.
                for i in target/cargo-bin-exe/*; do
                  [ -x "$i" ] || continue
                  crate2nixAddBin "$(basename "$i")"
                done
              ${testBinsFromBuild}else
                : # crateBin may be empty
                ${configuredBins}
              fi

              # Integration tests are named after their file as in buildRustCrate:
              # tests/<name>.rs and tests/<name>/main.rs.
              for t in tests/*.rs tests/*/main.rs; do
                [ -e "$t" ] || continue
                case "$t" in
                  */main.rs)
                    name=$(basename "$(dirname "$t")")
                    # Older nixpkgs name it <name>_main.
                    [ ! -e "$out/tests/''${name}_main" ] || continue
                    ;;
                  *) name=$(basename "$t" .rs) ;;
                esac
                bin=''${crate2nixBinsByCrateName[''${name//-/_}]:-}
                [ -n "$bin" ] || continue
                echo "crate2nix: cannot build the tests of ${old.crateName}:" >&2
                echo "  the integration test '$t' and the binary '$bin' have the same name." >&2
                echo "  buildRustCrate writes the test executables of both to the same file," >&2
                echo "  so one of them would silently not run." >&2
                echo "  Rename the integration test, e.g. to 'tests/''${name}_test.rs'." >&2
                exit 1
              done

              # Like cargo, name the test executables <target name>-<hash>, so
              # that they don't collide with the binaries. The library's already
              # has that form.
              # The extension of executables, e.g. `.exe`, stays at the end.
              crate2nixLibTest=${lib.escapeShellArg libTest}
              for f in "$out"/tests/*; do
                [ -e "$f" ] || continue
                file=$(basename "$f")
                base=''${file%"$crate2nixExe"}
                if [ "$base" = "$crate2nixLibTest" ]; then
                  name=${lib.escapeShellArg libCrateName}
                  kind=lib
                else
                  name=$base
                  if [ -n "''${crate2nixBins[$name]:-}" ]; then
                    kind=bin
                  else
                    kind=test
                  fi
                  hash=$(printf '%s' ${lib.escapeShellArg old.metadata}" $kind $name" | sha256sum | cut -c 1-10)
                  file="$name-$hash$crate2nixExe"
                  mv "$f" "$out/tests/$file"
                fi
                jq -n --arg file "$file" --arg name "$name" --arg kind "$kind" \
                  '{ ($file): { name: $name, kind: $kind } }'
              done | jq -s 'add // { } | to_entries | sort_by(.key) | from_entries' > "$out/tests.json"
            '';
        }
      );

  # The integration tests with `harness = false` in Cargo.toml whose
  # `required-features` are enabled, as Cargo.nix records them.
  testsWithoutHarness =
    { testCrate, crateConfig }:
    let
      features = testCrate.crateFeatures or [ ];
    in
    builtins.filter (
      t: !(t.harness or true) && lib.all (f: lib.elem f features) (t.requiredFeatures or [ ])
    ) (crateConfig.testTargets or [ ]);

  /*
    The arguments of buildRustCrate for the integration tests with `harness =
    false` in Cargo.toml: crate2nix's builds them as programs that decide with
    their exit code, like cargo. Others compile them with libtest's harness,
    so that they run no tests: with a warning. None for a crate without such
    tests, or whose Cargo.nix doesn't record them (from an older crate2nix).
    As with cargo, not those that need features that aren't enabled; they
    keep the harness and run nothing.
  */
  testsWithoutHarnessArgs =
    { testCrate, crateConfig }:
    let
      tests = testsWithoutHarness { inherit testCrate crateConfig; };
    in
    if tests == [ ] then
      { }
    else if buildRustCrateSupports "testsWithoutHarness" testCrate then
      { testsWithoutHarness = map (t: t.path) tests; }
    else
      lib.warn
        "crate2nix: the integration tests ${
          lib.concatMapStringsSep ", " (t: t.name) tests
        } of ${crateConfig.crateName} have `harness = false`, but don't run: this `buildRustCrate` compiles them with libtest's harness, which finds no tests in them. Use crate2nix's, see https://nix-community.github.io/crate2nix/30_building/90_build_rust_crate/"
        { };

  # The kinds of tests of crate2nixConfig's `test.run` (and `runTests`),
  # with the kinds of tests.json.
  testRunKinds = {
    lib = "lib";
    bins = "bin";
    integration = "test";
    doc = "doc";
  };

  # The value of a variable of `test.run`'s `env` in the shell.
  testRunEnvValue =
    v:
    if builtins.isBool v then
      (if v then "1" else "")
    else if builtins.isInt v then
      toString v
    else
      "${v}";

  /*
    The names of the test targets that Cargo.nix records for the workspace
    member with the config `crateConfig`, by the kinds of `test.run`. The
    test build can have others (see tests.json): buildRustCrate names
    integration tests after their files, and also builds those with `test =
    false`, which aren't recorded; and it leaves out binaries whose
    `required-features` aren't enabled.
  */
  recordedTestTargets =
    crateConfig:
    let
      libName = lib.replaceStrings [ "-" ] [ "_" ] (crateConfig.libName or crateConfig.crateName);
    in
    {
      lib = [ libName ];
      bins = map (b: b.name) (crateConfig.crateBin or [ ]);
      integration = map (t: t.name) (crateConfig.testTargets or [ ]);
      doc = [ libName ];
    };

  /*
    Whether `test.run` (`run`, see `testRunFor`) enables the target `name`
    of the kind `kind` (of `test.run`, e.g. `bins`): the most specific
    `enable` of `run."*"`, `run.<kind>."*"` and `run.<kind>.<name>` that
    isn't `null`, as in `testRun`; enabled without one.
  */
  testRunEnabled =
    run: kind: name:
    let
      forKind = run.${kind} or { };
      enables = builtins.filter (e: e != null) (
        map (l: l.enable or null) (
          [ run."*" ]
          ++ lib.optional (forKind ? "*") forKind."*"
          ++ lib.optional (forKind ? ${name}) forKind.${name}
        )
      );
    in
    enables == [ ] || lib.last enables;

  # `test.run` without settings, see `testRunFor`.
  emptyTestRun = {
    "*" = {
      enable = null;
      inputs = [ ];
      env = { };
      flags = [ ];
      preRun = "";
      postRun = "";
    };
  }
  // lib.mapAttrs (_: _: { }) testRunKinds;

  /*
    What the `flags` of `test.run`, arguments of libtest, mean for
    cargo-nextest, which starts a process for each test and itself chooses,
    schedules and reports them:

    * `list`: the arguments that choose tests (`--skip`, `--exact` and
      filters), for listing the tests of the executable.
    * `ignored`: "" (without the ignored tests), "only" (`--ignored`) or
      "all" (`--include-ignored`).
    * `testThreads`: the number of `--test-threads` or null.
    * `showOutput`: whether to print the output of tests that pass
      (`--nocapture`, `--show-output`).

    Any other flag is an error: libtest would get it for each test, or not at
    all, and it would silently mean something else. `where` says whose they
    are.
  */
  nextestFlags =
    where: flags:
    let
      empty = {
        options = [ ];
        filters = [ ];
        ignored = "";
        testThreads = null;
        showOutput = false;
      };
      fail =
        what:
        throw "crate2nix: ${where}: ${what} in `flags` of `test.run` doesn't work with cargo-nextest. It supports `--skip`, `--exact`, `--ignored`, `--include-ignored`, `--test-threads`, `--nocapture`, `--show-output` and filters; use `test.nextest.config` for others, or `engine = \"libtest\"` for the target.";
      threads =
        value: acc:
        if builtins.match "[1-9][0-9]*" value == null then
          fail "`--test-threads ${value}`"
        else
          acc // { testThreads = value; };
      ignored =
        value: acc:
        if
          !(builtins.elem acc.ignored [
            ""
            value
          ])
        then
          fail "`--ignored` together with `--include-ignored`"
        else
          acc // { ignored = value; };
      parse =
        acc: flags:
        let
          flag = builtins.head flags;
          rest = builtins.tail flags;
          # The value of an option that is an argument of its own.
          needsValue = v: if rest == [ ] then fail "`${flag}` without a value" else v;
          value = needsValue (builtins.head rest);
          afterValue = needsValue (builtins.tail rest);
          option = option: acc // { options = acc.options ++ option; };
        in
        if flags == [ ] then
          acc
        else if flag == "--skip" then
          parse (option [
            flag
            value
          ]) afterValue
        else if flag == "--test-threads" then
          parse (threads value acc) afterValue
        else if flag == "--" then
          acc // { filters = acc.filters ++ rest; }
        else
          parse (
            if lib.hasPrefix "--skip=" flag then
              option [ flag ]
            else if flag == "--exact" then
              if builtins.elem flag acc.options then acc else option [ flag ]
            else if lib.hasPrefix "--test-threads=" flag then
              threads (lib.removePrefix "--test-threads=" flag) acc
            else if flag == "--ignored" then
              ignored "only" acc
            else if flag == "--include-ignored" then
              ignored "all" acc
            else if
              builtins.elem flag [
                "--nocapture"
                "--no-capture"
                "--show-output"
              ]
            then
              acc // { showOutput = true; }
            else if lib.hasPrefix "-" flag then
              fail "`${flag}`"
            else
              acc // { filters = acc.filters ++ [ flag ]; }
          ) rest;
      parsed = parse empty flags;
    in
    {
      inherit (parsed) ignored testThreads showOutput;
      list = parsed.options ++ lib.optionals (parsed.filters != [ ]) ([ "--" ] ++ parsed.filters);
    };

  /*
    The text with all filtersets of a crate with the source `src`: those in
    `config` (`test.nextest.config`) and `filtersets`. Any package or test
    target that they name occurs in it. `null` if that isn't certain: with
    patterns for them, escapes for letters, `deps()` and `rdeps()`, which need
    the dependencies between all members, or a configuration that isn't known
    without building.

    Not a parser: too many names only cost running tests again, while a missing
    one is an error of cargo-nextest.
  */
  nextestFilterText =
    {
      config,
      src,
      filtersets,
    }:
    let
      # Any string, whatever its option.
      stringsIn =
        value:
        if builtins.isString value then
          [ value ]
        else if builtins.isList value then
          lib.concatMap stringsIn value
        else if builtins.isAttrs value && !(value ? outPath) then
          lib.concatMap stringsIn (builtins.attrValues value)
        else
          [ ];
      # Of a filtered source, the one before the filter: it has at least the
      # same files.
      directory = if builtins.isAttrs src then src.origSrc or null else src;
      configTexts =
        if config == { } then
          # cargo-nextest reads the file in the source, which may be an archive.
          if
            builtins.isPath directory
            && lib.pathIsDirectory directory
            && !(builtins.pathExists (directory + "/.config/nextest.toml"))
          then
            [ ]
          else
            null
        else if builtins.isPath config then
          [ (builtins.readFile config) ]
        else if builtins.isAttrs config && !(config ? outPath) then
          stringsIn config
        else
          null;
      text = lib.concatStringsSep "\n" (configTexts ++ filtersets);
      hasAny = strings: text: builtins.replaceStrings strings (map (_: "") strings) text != text;
      withoutSpace = builtins.replaceStrings [ " " "\t" "\r" "\n" ] [ "" "" "" "" ];
      # Whether `rest`, what follows a `(` after `before`, starts with a pattern
      # for packages or targets. Not in `test(..)` and `group(..)`.
      isPattern =
        before: rest:
        let
          argument = builtins.head (lib.splitString ")" rest);
          word = withoutSpace before;
        in
        !(lib.hasSuffix "test" word || lib.hasSuffix "group" word)
        && (
          hasAny [ "*" "?" "[" "{" "\\" ] argument
          || builtins.elem (builtins.substring 0 1 (withoutSpace argument)) [
            "~"
            "#"
            "/"
          ]
        );
      parts = lib.splitString "(" text;
      hasPatterns = builtins.elem true (lib.zipListsWith isPattern parts (builtins.tail parts));
      # In TOML, `b\u0069nary(api)` is `binary(api)`, and a line that ends with
      # `\` continues with the next word.
      escapes = [
        "\\u"
        "\\U"
        "\\x"
        "\\ "
        "\\\t"
        "\\\r"
        "\\\n"
      ];
    in
    if
      configTexts == null
      || hasAny ([ "deps" ] ++ escapes) text
      || hasAny [ "package" "binary" ] text && hasPatterns
    then
      null
    else
      text;

  /*
    What cargo-nextest needs to know about the crate with the config
    `crateConfig` and about the other workspace members, for
    `nextestMetadataScript`: `{ package; others; }`, each package with its
    `name`, `version`, `edition`, `authors`, `libKind`, `targets` (`{ kind;
    name; }`) and `dependencies` on other members.

    A filterset that names a package or a test binary that cargo-nextest
    doesn't know is an error, so it needs those of the other members whose
    names occur in `filterText` (see `nextestFilterText`), or if that is `null`
    all of them, with the dependencies between members. No more than that, and
    without versions, as any change here runs the tests again.
  */
  nextestPackages =
    {
      crateConfig,
      filterText,
    }:
    let
      isNamed =
        name: filterText == null || builtins.replaceStrings [ name ] [ "" ] filterText != filterText;
      # The binary ID of a library is the name of its package.
      onlyNamed =
        package:
        package
        // {
          targets = builtins.filter (
            t: isNamed t.name || t.kind == package.libKind && isNamed package.name
          ) package.targets;
        };
      packageOf =
        crate:
        let
          libKind = if crate.procMacro or false then "proc-macro" else "lib";
          recorded = recordedTestTargets crate;
          target = kind: name: { inherit kind name; };
          dependenciesOf =
            kind: dependencies:
            map
              (id: {
                inherit kind;
                name = crates.${id}.crateName;
              })
              (
                lib.unique (
                  builtins.filter (id: builtins.elem id workspaceMemberIds) (map (d: d.packageId) dependencies)
                )
              );
        in
        {
          name = crate.crateName;
          version = "0.0.0";
          edition = crate.edition or "2015";
          authors = [ ];
          inherit libKind;
          targets =
            lib.optionals (crate.hasLib or true) (map (target libKind) recorded.lib)
            ++ map (target "bin") recorded.bins
            ++ map (target "test") (lib.unique (recorded.integration ++ crate.integrationTestNames or [ ]));
          # Only `deps()` and `rdeps()` need them.
          dependencies = lib.optionals (filterText == null) (
            dependenciesOf null (crate.dependencies or [ ])
            ++ dependenciesOf "dev" (crate.devDependencies or [ ])
            ++ dependenciesOf "build" (crate.buildDependencies or [ ])
          );
        };
    in
    {
      package = packageOf crateConfig // {
        inherit (crateConfig) version;
        authors = crateConfig.authors or [ ];
      };
      others = builtins.filter (package: package.targets != [ ] || isNamed package.name) (
        map (id: onlyNamed (packageOf crates.${id})) (
          builtins.filter (id: crates.${id}.crateName != crateConfig.crateName) workspaceMemberIds
        )
      );
    };

  /*
    The jq programs that write what cargo and cargo-nextest would find out
    about the build: `cargo`, the output of `cargo metadata`, and `binaries`,
    that of `cargo nextest list --list-type binaries-only`, for the test
    executables with the names and paths in the arguments. Both get
    `$packages` (`nextestPackages`), `$tests` (tests.json) and `$root`, the
    directory that the tests run in, as the root of the workspace and the
    directory of the crate.
  */
  nextestMetadataScript =
    let
      common = ''
        def package($dir): . + { $dir, id: "path+file://\($dir)#\(.name)@\(.version)" };
        ($packages[0].package | package($root)) as $package
        | ($packages[0].others | map(package("\($root)/target/crate2nix-nextest/members/\(.name)"))) as $others
        | def kind: if .kind == "lib" then $package.libKind else .kind end;
      '';
    in
    {
      cargo = common + ''
        ([$package, $others[]] | map({ key: .name, value: . }) | from_entries) as $byName
        | {
          version: 1,
          workspace_root: $root,
          target_directory: "\($root)/target",
          metadata: null,
          workspace_members: [$byName[].id],
          workspace_default_members: [$package.id],
          packages: [
            $byName[] | . as $p | {
              name, version, id, edition, authors,
              source: null,
              features: {},
              manifest_path: "\(.dir)/Cargo.toml",
              dependencies: [
                .dependencies[] | {
                  name, kind,
                  source: null, req: "*", rename: null, optional: false,
                  uses_default_features: true, features: [], target: null,
                  path: $byName[.name].dir
                }
              ],
              targets: (
                .targets + (if .id == $package.id then [$tests[0][] | { kind: kind, name }] else [] end)
                | unique
                | map({
                  kind: [.kind],
                  crate_types: [if .kind == "lib" or .kind == "proc-macro" then .kind else "bin" end],
                  name,
                  src_path: "\($p.dir)/\(.kind)/\(.name).rs",
                  edition: $p.edition,
                  doc: false, doctest: false, test: true
                })
              )
            }
          ],
          resolve: {
            root: $package.id,
            nodes: [
              $byName[] | {
                id,
                features: [],
                dependencies: ([.dependencies[] | $byName[.name].id] | unique),
                deps: (
                  .dependencies | group_by(.name) | map({
                    name: (.[0].name | gsub("-"; "_")),
                    pkg: $byName[.[0].name].id,
                    dep_kinds: map({ kind, target: null })
                  })
                )
              }
            ]
          }
        }
      '';
      binaries = common + ''
        def platform: if . == "proc-macro" then "host" else "target" end;
        {
          "rust-build-meta": {
            "target-directory": "\($root)/target",
            "base-output-directories": ["debug"],
            "non-test-binaries": {
              ($package.id): [
                $bins[] | {
                  name: ., kind: "bin-exe", path: "debug/\(.)",
                  "build-platform": ($package.libKind | platform)
                }
              ]
            },
            "build-script-out-dirs": {},
            "linked-paths": [],
            "target-platforms": [],
            "target-platform": null
          },
          "rust-binaries": (
            $ARGS.positional as $args
            | [
              range(0; $args | length; 2) as $i
              | $tests[0][$args[$i]]
              | kind as $kind
              | (
                $package.name
                + if $kind == $package.libKind then "" elif $kind == "test" then "::\(.name)" else "::\($kind)/\(.name)" end
              ) as $id
              | {
                key: $id,
                value: {
                  "binary-id": $id,
                  "binary-name": .name,
                  "package-id": $package.id,
                  kind: $kind,
                  "binary-path": $args[$i + 1],
                  "build-platform": ($package.libKind | platform)
                }
              }
            ]
            | from_entries
          )
        }
      '';
    };

  /*
    The jq program that reads `{ group; filter; tests; }` of each group of
    tests of the crate `$crate` and prints the error message if a test is in
    several of them.
  */
  nextestOverlapScript = ''
    . as $groups
    | [$groups[] | .group as $group | .tests[] | { test: ., $group }]
    | group_by(.test)
    | map({ test: .[0].test, groups: map(.group) } | select(.groups | length > 1))
    | select(length > 0)
    | (map(.groups[]) | unique) as $overlapping
    | (if length == 1 then "1 test of \($crate) is" else "\(length) tests of \($crate) are" end) as $tests
    | "crate2nix: error: \($tests) in several groups of `test.groups` and would run in each of them:",
      "",
      (.[] | "  \(.test): \(.groups | join(", "))"),
      "",
      "Leave each test in one group: subtract one filter from the other, `<filter> - <other filter>`.",
      "The filters of these groups:",
      "",
      ($groups[] | select(.group | IN($overlapping[])) | "  \(.group): \(.filter)")
  '';

  /*
    The derivation that runs the test executables of the kinds `testKinds`
    ("lib", "bin", "test", "doc", see selectedTestKinds) of `testCrate`, the
    crate built in the test graph, with the crate's binaries next to them,
    in a writable copy of `testCrate`'s source (e.g. crate2nixConfig's
    `test.build.src`). Its output is the log.

    With crate2nix's buildRustCrate, the binaries are those of the test
    build, built for CARGO_BIN_EXE_<name>, so that running the tests doesn't
    need `crate`, the normal build. Like cargo, a test build of only some
    kinds has them only for integration tests (`"integration"`): `[ "lib" ]` runs
    without binaries, as `cargo test --lib`. With another buildRustCrate,
    they are those of `crate`.

    crateConfig: the config of the crate, for its binary targets
    testCrateFlags: list of flags to pass to the test exectuable
    testInputs: list of packages that should be available during test execution
    inCheckPhase: run the tests in the `checkPhase`, between `runHook
      preCheck` and `runHook postCheck`, so that setup hooks such as nixpkgs'
      `postgresqlTestHook` work, as the `tests` check does. `runTests` runs
      them in the `buildPhase`, so that its derivations don't change.
    testBuild: the test build of `testCrate` (see `crateTestBuild`), if it is
      shared with other derivations, e.g. by the `tests` and `doctests` checks;
      with doctests if "doc" is in `testKinds`.
    run: crate2nixConfig's `test.run` settings of the crate (see
      `testRunFor`): each test executable runs with the settings of its
      target, and those that aren't enabled are skipped.
    only: with `run`, the names of the targets to run, whatever `run`
      enables, or `null`.
    withRunner: with `run`, the targets (`{ <kind of test.run> = [ <name> ];
      }`) that run with a runner of their own (`test.run.<kind>.<target>.runner`),
      not here; their `inputs` and `env` don't apply here either.
    asScript: instead of the derivation, a program that runs the tests in
      a writable copy of the source in a temporary directory, without the
      setup hooks of the inputs, for `runScript` of a runner.
    extraRun: with `run`, settings (as `run."*"`) after all of `run`'s.
    namedTargets: the single targets that crate2nixConfig configures for this
      crate, see `testTargetsFor`. With `inCheckPhase`, one that should run
      but isn't in tests.json fails the derivation, or is a warning in the
      log if Cargo.nix records it (see `recordedTestTargets`), e.g. without
      its `required-features`.
    engine: with `run`, what runs the test executables, unless the `engine`
      of `run` says otherwise: "libtest" or "nextest", see `test.engine` in
      config.nix.
    nextest: the settings of cargo-nextest, `{ package; config; profile;
      }`, see `test.nextest` in config.nix.
    group: with cargo-nextest, runs only the tests of this group, an entry
      of `testGroupsFor` in config.nix. The targets that run with libtest
      belong to (the first partition of) the group `rest`.
    compareGroups: with cargo-nextest, runs no tests, but lists those of
      each of these groups, `{ <group> = <filterset>; }`, and fails if a test
      is in several of them. With the settings that decide which tests there
      are, as with `group`, but without `inputs`, `preRun` and `postRun`.
    noTests: with cargo-nextest, whether it is fine ("pass") or an error
      ("fail") if it runs no test at all.
    manifestDirInStore: without `testBuild`, that of `crateTestBuild`.
    testPkgs: the package set that the crate is built for, see `rootPkgsOf`.
      With that of another platform, nixpkgs would skip the `checkPhase`.

    With `run`, the setup hooks that `runHook preCheck` and `runHook
    postCheck` run see the variables of `env`, too (see `envForHooks`); each
    test executable only those of its target. `preRun` and `postRun` run around
    each test executable, so after the `preCheck` hooks, e.g. with the
    database that one started.

    Like `cargo test`, the tests run with `CARGO_MANIFEST_DIR` set to the
    directory they run in, the writable copy of the source. For insta,
    `INSTA_WORKSPACE_ROOT` is that directory, too, and `INSTA_UPDATE` is
    `no`, unless `env` sets them.

    With cargo-nextest, the targets run together in one `cargo nextest run`,
    which gets the executables and what cargo would tell about them from
    `nextestMetadataScript`. An executable whose target has `env` or `flags`
    is replaced by a script that sets them and `exec`s it. A target with
    `preRun` or `postRun` gets a run of its own, in the same shell as these,
    so that they mean the same as with libtest.
  */
  testRun =
    {
      crate,
      testCrate,
      crateConfig ? { },
      testKinds,
      testCrateFlags ? [ ],
      testInputs ? [ ],
      testPreRun ? "",
      testPostRun ? "",
      name ? "run-tests-${testCrate.name}",
      inCheckPhase ? false,
      testBuild ? null,
      run ? null,
      only ? null,
      extraRun ? null,
      withRunner ? { },
      asScript ? false,
      namedTargets ? { },
      engine ? "libtest",
      nextest ? { },
      noTests ? "pass",
      group ? null,
      compareGroups ? null,
      manifestDirInStore ? false,
      testPkgs ? pkgs,
    }:
    let
      # The documentation tests of the library, unless it has
      # `doctest = false`.
      runDoctests = lib.elem "doc" testKinds && (crateConfig.libDoctest or true);
      # Without `testBuild`, the kinds of test executables to build: only
      # those that run. With all of them, `null`: the test build stays that
      # of `testBuildOnly`, so that both are built once.
      testBuildKinds =
        let
          kinds = lib.filter (kind: kind != "doc") testKinds;
        in
        if
          lib.all (kind: lib.elem kind kinds) [
            "lib"
            "bin"
            "test"
          ]
        then
          null
        else
          kinds;
      drv =
        if testBuild != null then
          testBuild
        else
          crateTestBuild {
            inherit testCrate crateConfig manifestDirInStore;
            doctests = runDoctests;
            testKinds = testBuildKinds;
          };
      # If the user hasn't set any pre/post commands, we don't want to
      # insert empty lines. This means that any existing users of crate2nix
      # don't get a spurious rebuild unless they set these explicitly.
      testCommandFor =
        command:
        pkgs.lib.concatStringsSep "\n" (
          pkgs.lib.filter (s: s != "") [
            testPreRun
            "${command} 2>&1 | tee -a $out"
            testPostRun
          ]
        );
      # `testPreRun` may set `f`, e.g. to a script that wraps the test.
      testCommand = testCommandFor "$f $testCrateFlags";
      # See above.
      binariesFromTestBuild = buildRustCrateSupports "testKinds" testCrate;
      # Like cargo, rustdoc gets the `[env]` variables of
      # .cargo/config.toml (but not its rustflags, which cargo only
      # passes to rustc), and its rustdocflags (as cargo, only with
      # `--target` for the crates of the target).
      dotCargoConfigEnv = dotCargoConfigResolved.env.vars;
      doctestRustdocflags = lib.optionalString (
        dotCargoConfigRustdocflags != [ ]
        && testPkgs.stdenv.hostPlatform.config == stdenv.hostPlatform.config
      ) "${lib.escapeShellArgs dotCargoConfigRustdocflags} ";
      doctestCommandWith =
        runner: args:
        if dotCargoConfigEnv == { } then
          "${runner} ${doctestRustdocflags}$doctestFlags${args}"
        else
          "(source ${testPkgs.buildPackages.writeText "crate2nix-cargo-config-env.sh" (dotCargoConfigLib.envHookScript dotCargoConfigEnv)}; crate2nixSetCargoConfigEnv; exec ${runner} ${doctestRustdocflags}$doctestFlags${args})";
      doctestCommand = doctestCommandWith "$f" "";
      # With `run` (crate2nixConfig's `test.run`, see `testRunFor`): the
      # settings of each test target, from the most general to the most
      # specific of `run."*"`, `run.<kind>."*"` and `run.<kind>.<target>`.
      configKinds = lib.mapAttrs' (kind: jsonKind: lib.nameValuePair jsonKind kind) testRunKinds;
      # The integration tests with `harness = false`, by their names in
      # tests.json, those of their files (see `crateTestBuild`). None if no
      # target can run with cargo-nextest: then they are like the others.
      withoutHarness =
        let
          engines = [
            engine
            (run."*".engine or null)
            (if extraRun == null then null else extraRun.engine or null)
          ]
          ++ map (s: s.engine or null) (
            lib.concatMap (kind: builtins.attrValues (run.${kind} or { })) (builtins.attrValues configKinds)
          );
          nameOf = t: lib.removeSuffix ".rs" (baseNameOf (lib.removeSuffix "/main.rs" (t.path or t.name)));
        in
        lib.optionals (run != null && lib.elem "nextest" engines) (
          map nameOf (testsWithoutHarness {
            inherit testCrate crateConfig;
          })
        );
      # The targets of the kind `jsonKind` that may run differently than the
      # other ones of the kind (`"*"`).
      targetsWithSettings =
        jsonKind:
        lib.unique (
          builtins.filter (n: n != "*") (builtins.attrNames (run.${configKinds.${jsonKind}} or { }))
          ++ lib.optionals (jsonKind == "test") withoutHarness
          ++ (if only == null then [ ] else only)
        );
      # The settings of the target `name` (`"*"` for one without settings of
      # its own) of the kind `jsonKind`, as in tests.json.
      targetSettings =
        jsonKind: name:
        let
          kind = run.${configKinds.${jsonKind}} or { };
          levels = [
            run."*"
          ]
          ++ lib.optional (kind ? "*") kind."*"
          ++ lib.optional (name != "*" && kind ? ${name}) kind.${name}
          ++ lib.optional (extraRun != null) extraRun;
          enables = builtins.filter (e: e != null) (map (l: l.enable) levels);
          # A program without libtest's harness needn't know the arguments
          # with which cargo-nextest asks for its tests: only if the target
          # itself has `engine = "nextest"`.
          engineLevels =
            if
              jsonKind == "test"
              && lib.elem name withoutHarness
              && (kind.${name} or { }).engine or null != "nextest"
            then
              [ { engine = "libtest"; } ]
            else
              levels;
          engineOfTarget = lib.foldl' (
            engine: l: if l.engine or null == null then engine else l.engine
          ) engine engineLevels;
          notInGroup =
            engineOfTarget != "nextest"
            && (compareGroups != null || group != null && !(group.isRest && group.isFirst));
        in
        {
          inherit notInGroup;
          ownRunner = only == null && lib.elem name (withRunner.${configKinds.${jsonKind}} or [ ]);
          enable =
            if only == null && lib.elem name (withRunner.${configKinds.${jsonKind}} or [ ]) then
              false
            else if notInGroup then
              false
            else if only != null then
              lib.elem jsonKind testKinds && lib.elem name only
            else if enables == [ ] then
              lib.elem jsonKind testKinds
            else
              lib.last enables;
          # A program without libtest's harness that opted in.
          customHarness = jsonKind == "test" && lib.elem name withoutHarness;
          engine = engineOfTarget;
          env = lib.mapAttrs (_: testRunEnvValue) (lib.foldl' (env: l: env // l.env) { } levels);
          flags = lib.concatMap (l: l.flags) levels;
          preRun = lib.concatStringsSep "\n" (builtins.filter (s: s != "") (map (l: l.preRun) levels));
          postRun = lib.concatStringsSep "\n" (builtins.filter (s: s != "") (map (l: l.postRun) levels));
        };
      # A shell command that runs the test `$crate2nixTest` of the kind `jsonKind` and
      # with the name `name` with its settings; `command flags` is the
      # command with the flags of the settings.
      runTargetWith =
        command: jsonKind: name:
        let
          s = targetSettings jsonKind name;
        in
        if !s.enable then
          ''echo "Skipping the $kind test $name: ${
            if s.ownRunner then
              "it runs with its runner (test.run.${configKinds.${jsonKind}}.${name}.runner)"
            else if s.notInGroup then
              "it runs with libtest, in the group rest"
            else if only != null then
              "not selected"
            else
              "not enabled in test.run"
          }" | tee -a $out''
        else
          ''
            (
              ${
                lib.concatStrings (lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg v}\n") s.env)
              }${s.preRun}
              ${command s.flags} 2>&1 | tee -a "$crate2nixLog"
              ${s.postRun}
            )${lib.optionalString (only != null) "\ncrate2nixRan=\"$crate2nixRan $name\""}'';
      # The shell `case` for the target `word`, "<kind>/<name>" as in
      # tests.json, with `body jsonKind name` for each target with settings of
      # its own, and with the name `"*"` for the other ones of a kind.
      targetCase =
        word: body:
        let
          branch = pattern: body: "  ${pattern})\n${body}\n  ;;\n";
          jsonKinds = builtins.filter (k: lib.elem k testKinds) (builtins.attrValues testRunKinds);
          named = lib.concatMap (
            jsonKind:
            map (name: branch (lib.escapeShellArg "${jsonKind}/${name}") (body jsonKind name)) (
              targetsWithSettings jsonKind
            )
          ) jsonKinds;
          general = map (jsonKind: branch "${lib.escapeShellArg jsonKind}/*" (body jsonKind "*")) jsonKinds;
        in
        ''
          case "${word}" in
          ${lib.concatStrings (named ++ general)}esac
        '';
      # Runs the test executable `$crate2nixTest` of the kind `$kind` and the name `$name`
      # with its settings.
      runTargetCase = command: targetCase "$kind/$name" (runTargetWith command);

      # The settings of the test executables that cargo-nextest runs, for the
      # targets with settings of their own and the other ones of each kind.
      nextestSettings =
        if run == null then
          [ ]
        else
          builtins.filter (s: s.enable && s.engine == "nextest") (
            lib.concatMap (
              jsonKind:
              map (targetSettings jsonKind) (
                if only != null then only else [ "*" ] ++ targetsWithSettings jsonKind
              )
            ) (lib.remove "doc" testKinds)
          );
      usesNextest = nextestSettings != [ ] || group != null || compareGroups != null;
      nextestPackage =
        if nextest.package or null != null then nextest.package else testPkgs.cargo-nextest;
      nextestConfig = nextest.config or { };
      nextestConfigFile =
        if builtins.isAttrs nextestConfig && !(lib.isDerivation nextestConfig) then
          (testPkgs.formats.toml { }).generate "nextest.toml" nextestConfig
        else
          nextestConfig;
      groupFilterset = if group == null then null else group.filterset;
      # The tests of the group.
      nextestArgs =
        lib.optionals (groupFilterset != null) [
          "-E"
          groupFilterset
        ]
        ++ lib.optionals (group != null && group.partition != null) [
          "--partition"
          group.partition
        ];
      flagsFor = s: nextestFlags testCrate.crateName s.flags;
      isWorkspaceRoot = (crateConfig.localCrate.relativePath or null) == "";
      filtersets =
        lib.optional (groupFilterset != null) groupFilterset
        ++ lib.optionals (compareGroups != null) (builtins.attrValues compareGroups);
      nextestPackagesFile = testPkgs.writeText "crate2nix-nextest-packages.json" (
        builtins.toJSON (nextestPackages {
          inherit crateConfig;
          # Without `config` and groups, only the file of the workspace's
          # directory may name other members.
          filterText =
            if nextestConfig == { } && filtersets == [ ] && !isWorkspaceRoot then
              ""
            else
              nextestFilterText {
                inherit filtersets;
                config = nextestConfig;
                src = testCrate.src or crate.src;
              };
        })
      );
      # crate2nix's defaults for cargo-nextest, which the configuration of the
      # user overrides (`--tool-config-file`): all tests run, also after a
      # failure, as the log is all that a failed derivation leaves; and the
      # groups for `--test-threads`.
      nextestToolConfig = testPkgs.writeText "crate2nix-nextest.toml" (
        ''
          [profile.default]
          fail-fast = false
        ''
        +
          lib.concatMapStrings
            (threads: ''

              [test-groups."@tool:crate2nix:test-threads-${threads}"]
              max-threads = ${threads}
            '')
            (lib.unique (builtins.filter (n: n != null) (map (s: (flagsFor s).testThreads) nextestSettings)))
      );
      # The arguments of all cargo-nextest commands.
      nextestOptions =
        "--cargo-metadata \"$crate2nixNextestDir/cargo-metadata.json\""
        + " --tool-config-file \"crate2nix:$crate2nixNextestDir/crate2nix.toml\" --user-config-file none"
        + lib.optionalString (nextestConfig != { }) " --config-file ${nextestConfigFile}"
        + " --profile ${lib.escapeShellArg (nextest.profile or "default")}";
      # Before the test executables: the metadata and the functions.
      nextestSetup = ''
        # cargo-nextest
        set -eo pipefail
        crate2nixNextestDir=$PWD/target/crate2nix-nextest
        mkdir -p "$crate2nixNextestDir/bin"
        # cargo-nextest wants the workspace's Cargo.toml, but doesn't read it.
        [ -e Cargo.toml ] || touch Cargo.toml
        cp ${nextestToolConfig} "$crate2nixNextestDir/crate2nix.toml"
        chmod +w "$crate2nixNextestDir/crate2nix.toml"
        crate2nixNextestMetadata() {
          jq -n --arg root "$PWD" --slurpfile packages ${nextestPackagesFile} --slurpfile tests ${drv}/tests.json "$@"
        }
        crate2nixNextestMetadata -f ${testPkgs.writeText "crate2nix-nextest-cargo.jq" nextestMetadataScript.cargo} \
          > "$crate2nixNextestDir/cargo-metadata.json"
        crate2nixNextestBins=$(for i in ${if binariesFromTestBuild then drv else crate}/bin/*; do
          [ ! -f "$i" ] || basename "$i"
        done | jq -R . | jq -s .)
        # The run <1> has the test executables <name in tests/> <path> ...
        crate2nixNextestPrepare() {
          local run=$1
          shift
          crate2nixNextestMetadata --argjson bins "$crate2nixNextestBins" \
            -f ${testPkgs.writeText "crate2nix-nextest-binaries.jq" nextestMetadataScript.binaries} --args "$@" \
            > "$crate2nixNextestDir/binaries-$run.json"
        }
        # Fails, i.e. exits, whatever the shell options, which `preRun` or a
        # setup hook may have changed: with the status of cargo-nextest and not
        # that of the pipe.
        crate2nixNextestRun() {
          local code
          rm -f "$crate2nixNextestDir/exit-code"
          {
            code=0
            NEXTEST_NO_TESTS=fail ${nextestPackage}/bin/cargo-nextest nextest run \
              ${nextestOptions} \
              --binaries-metadata "$crate2nixNextestDir/binaries-$1.json" \
              --show-progress none${
                lib.concatMapStrings (arg: " ${lib.escapeShellArg arg}") nextestArgs
              } || code=$?
            echo "$code" > "$crate2nixNextestDir/exit-code"
          } 2>&1 | tee -a "$crate2nixLog"
          code=$(cat "$crate2nixNextestDir/exit-code") || exit 1
          # Exit code 4: no tests to run. Another run may have some, see the
          # end.
          if [ "$code" = 4 ]; then
            return 0
          fi
          if [ "$code" != 0 ]; then
            exit "$code"
          fi
          touch "$crate2nixNextestDir/ran"
        }
        # The test executables of the run for all targets without `preRun` and
        # `postRun`.
        crate2nixNextestShared=()
        # The names of all targets that cargo-nextest runs.
        crate2nixNextestNames=""
      '';
      # What replaces the test executable `$crate2nixExe` for cargo-nextest,
      # which calls it with `--list --format terse` for all tests, the same
      # with `--ignored` for the ignored ones, and with `--exact <test>
      # --nocapture` for each test. Only the listing gets the flags that
      # choose tests: with `--skip` for a single test, libtest would run
      # nothing and succeed.
      nextestWrapper =
        name: s: exports:
        let
          flags = flagsFor s;
          command = args: "exec \"$crate2nixExe\" \"$@\"${args}\n";
        in
        ''
          crate2nixList=""
          crate2nixIgnored=""
          for crate2nixArg in "$@"; do
            case "$crate2nixArg" in
              --list) crate2nixList=1 ;;
              --ignored) crate2nixIgnored=1 ;;
            esac
          done
        ''
        + exports
        + "if [ -n \"$crate2nixList\" ]; then\n"
        # A program that ignores the arguments would have no tests for
        # cargo-nextest, and pass. Before `flags` choose among them. Not for
        # `compareGroups`, where the tests may lack what lists them (`preRun`).
        + lib.optionalString (s.customHarness && compareGroups == null) ''
          if [ -z "$crate2nixIgnored" ]; then
            crate2nixTests=$("$crate2nixExe" --list --format terse) || exit
            case "$crate2nixTests"$'\n' in
              *": test"$'\n'* | *": benchmark"$'\n'*) ;;
              *)
                echo ${lib.escapeShellArg "crate2nix: error: the test target ${name} of ${testCrate.crateName} has `harness = false` and `engine = \"nextest\"`, but lists no tests with `--list --format terse`. Remove `test.run.integration.${name}.engine` to run it as a program."} >&2
                exit 1
                ;;
            esac
          fi
        ''
        # With `--ignored` or `--include-ignored` in `flags`, all listed tests
        # run: none is ignored for cargo-nextest.
        + lib.optionalString (flags.ignored != "") "[ -z \"$crate2nixIgnored\" ] || exit 0\n"
        + command (
          lib.optionalString (flags.ignored == "only") " --ignored"
          + lib.concatMapStrings (flag: " ${lib.escapeShellArg flag}") flags.list
        )
        + "fi\n"
        + command (lib.optionalString (flags.ignored != "") " --include-ignored");
      # As `runTargetWith`, for a target that cargo-nextest runs.
      nextestTarget =
        jsonKind: name:
        let
          s = targetSettings jsonKind name;
          flags = flagsFor s;
          exports = lib.concatStrings (
            lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg v}\n") s.env
          );
          ownRun = compareGroups == null && (s.preRun != "" || s.postRun != "");
          needsWrapper =
            ownRun || s.customHarness || s.env != { } || flags.list != [ ] || flags.ignored != "";
          override = setting: ''
            printf '\n[[profile.default.overrides]]\nfilter = "binary_id(=%s)"\n%s\n' "$crate2nixNextestId" ${lib.escapeShellArg setting} \
              >> "$crate2nixNextestDir/crate2nix.toml"
          '';
        in
        ''
          crate2nixNextestPath=$PWD/$f
          crate2nixNextestNames="$crate2nixNextestNames $name"
        ''
        + lib.optionalString needsWrapper ''
          crate2nixNextestPath=$crate2nixNextestDir/bin/$file
          {
            printf '#!%s\ncrate2nixExe=%q\n' ${testPkgs.runtimeShell} "$PWD/$f"
            printf '%s' ${
              lib.escapeShellArg (
                nextestWrapper name s (
                  # In a run of its own, the `env` is that of the shell, which
                  # `preRun` may change. cargo-nextest sets this one itself.
                  if ownRun then
                    "export CARGO_MANIFEST_DIR=$crate2nixManifestDir\nunset crate2nixManifestDir\n"
                  else
                    exports
                )
              )
            }
          } > "$crate2nixNextestPath"
          chmod +x "$crate2nixNextestPath"
        ''
        + lib.optionalString (flags.testThreads != null || flags.showOutput) (
          ''
            case "$kind" in
              lib) crate2nixNextestId=${testCrate.crateName} ;;
              bin) crate2nixNextestId=${testCrate.crateName}::bin/$name ;;
              *) crate2nixNextestId=${testCrate.crateName}::$name ;;
            esac
          ''
          + lib.optionalString (flags.testThreads != null) (
            override "test-group = \"@tool:crate2nix:test-threads-${flags.testThreads}\""
          )
          + lib.optionalString flags.showOutput (override "success-output = \"immediate\"")
        )
        + (
          if ownRun then
            ''
              crate2nixNextestPrepare "$file" "$file" "$crate2nixNextestPath"
              crate2nixNextestTarget=$file
              (
                ${exports}${s.preRun}
                set -eo pipefail
                export crate2nixManifestDir=$CARGO_MANIFEST_DIR
                crate2nixNextestRun "$crate2nixNextestTarget"
                touch "$crate2nixNextestDir/done-$crate2nixNextestTarget"
                ${s.postRun}
              )
              crate2nixNextestCode=$?
              if [ "$crate2nixNextestCode" != 0 ]; then
                exit "$crate2nixNextestCode"
              fi
              # E.g. after `exit 0` in `preRun`.
              if [ ! -e "$crate2nixNextestDir/done-$crate2nixNextestTarget" ]; then
                echo "crate2nix: error: \`preRun\` of the test target $name ($kind) of ${testCrate.crateName} ended before its tests ran" >&2
                exit 1
              fi
            ''
          else
            ''
              crate2nixNextestShared+=("$file" "$crate2nixNextestPath")
            ''
        )
        + lib.optionalString (only != null) "crate2nixRan=\"$crate2nixRan $name\"\n";
      # Instead of `nextestFinish`, for `compareGroups`.
      nextestCompare = ''
        # <group> <filterset>
        crate2nixNextestList() {
          local code=0
          ${nextestPackage}/bin/cargo-nextest nextest list \
            ${nextestOptions} \
            --binaries-metadata "$crate2nixNextestDir/binaries-shared.json" \
            --message-format json -E "$2" \
            > "$crate2nixNextestDir/list.json" 2> "$crate2nixNextestDir/list.log" || code=$?
          if [ "$code" != 0 ]; then
            cat "$crate2nixNextestDir/list.log" >&2
            echo "crate2nix: error: cargo-nextest can't list the tests of the group $1 of ${testCrate.crateName}" >&2
            exit "$code"
          fi
          # Those that would run, e.g. not the ignored ones.
          jq --arg group "$1" --arg filter "$2" '{
            $group,
            $filter,
            tests: [
              ."rust-suites"[]
              | ."binary-id" as $id
              | .testcases
              | to_entries[]
              | select(.value."filter-match".status == "matches")
              | "\($id) \(.key)"
            ]
          }' "$crate2nixNextestDir/list.json" >> "$crate2nixNextestDir/groups.json"
        }

        if [ -n "''${crate2nixNextestShared[*]}" ]; then
          crate2nixNextestPrepare shared "''${crate2nixNextestShared[@]}"
        ${lib.concatStrings (
          lib.mapAttrsToList (name: filterset: ''
            crate2nixNextestList ${
              lib.escapeShellArgs [
                name
                filterset
              ]
            }
          '') compareGroups
        )}
          jq -r '"\(.group): \(.tests | length) test\(if .tests | length == 1 then "" else "s" end)"' "$crate2nixNextestDir/groups.json" | tee -a "$crate2nixLog"
          jq -rs --arg crate ${lib.escapeShellArg testCrate.crateName} \
            -f ${testPkgs.writeText "crate2nix-nextest-groups.jq" nextestOverlapScript} \
            "$crate2nixNextestDir/groups.json" > "$crate2nixNextestDir/overlap"
          if [ -s "$crate2nixNextestDir/overlap" ]; then
            cat "$crate2nixNextestDir/overlap" >&2
            exit 1
          fi
        fi
      '';
      # After the loop over the test executables.
      nextestFinish = ''

        if [ -n "''${crate2nixNextestShared[*]}" ]; then
          crate2nixNextestPrepare shared "''${crate2nixNextestShared[@]}"
          crate2nixNextestRun shared
        fi
      ''
      + lib.optionalString (noTests == "fail") ''
        if [ ! -e "$crate2nixNextestDir/ran" ]${
          # Of `runTests`: only if cargo-nextest got any of the targets.
          lib.optionalString (group == null) " && [ -n \"$crate2nixNextestNames\" ]"
        }; then
          echo ${
            if group != null then
              lib.escapeShellArg "crate2nix: error: cargo-nextest ran no tests of ${testCrate.crateName}: the group `${toString groupFilterset}` selects none"
            else
              "\"crate2nix: error: the selected targets of ${testCrate.crateName} that run with cargo-nextest have no tests to run:$crate2nixNextestNames\""
          } >&2
          exit 1
        fi
      '';
      groupCommands = group != null && (group.preRun != "" || group.postRun != "");
      # Prints "<file> <kind> <name>" of the test executables of `testKinds`.
      selectTests = ''
        jq -r --argjson kinds ${lib.escapeShellArg (builtins.toJSON testKinds)} \
          'to_entries[] | select(.value.kind as $k | $kinds | index($k)) | "\(.key) \(.value.kind) \(.value.name)"' \
          ${drv}/tests.json'';
      # The name of the target of the documentation tests.
      docName = lib.replaceStrings [ "-" ] [ "_" ] (testCrate.libName or testCrate.crateName);
      # The `env` of the tests for the setup hooks, which run once for all
      # targets, around `script`. Not `PATH`: the hooks need that of the
      # `inputs`. Which targets there are is only known from tests.json.
      envForHooks = env: lib.mapAttrs (_: testRunEnvValue) (removeAttrs env [ "PATH" ]);
      hooksNeedEnv =
        run != null
        && compareGroups == null
        && lib.any (s: envForHooks s.env != { }) (
          [ run."*" ]
          ++ lib.optional (extraRun != null) extraRun
          ++ lib.concatMap (jsonKind: builtins.attrValues (ownSettings jsonKind)) testKinds
        );
      # The settings of `run` for the targets of the kind `jsonKind`, without
      # those of the targets with a runner of their own.
      ownSettings =
        jsonKind:
        removeAttrs (run.${configKinds.${jsonKind}} or { }) (withRunner.${configKinds.${jsonKind}} or [ ]);
      checkPhaseWithHooks =
        if !hooksNeedEnv then
          "runHook preCheck\n" + script + "\nrunHook postCheck\n"
        else
          ''
            # The `env` for the setup hooks: that of the targets that run. If
            # they have different values for a variable, that of
            # `test.run."*"`, or none without one.
            # (-g: also there for failure hooks.)
            declare -gA crate2nixHookEnv=() crate2nixConflicts=() crate2nixOldEnv=() crate2nixChangedEnv=()
            crate2nixAddHookEnv() {
              if [ -z "''${crate2nixHookEnv[$1]+set}" ]; then
                crate2nixHookEnv[$1]=$2
              elif [ "''${crate2nixHookEnv[$1]}" != "$2" ]; then
                crate2nixConflicts[$1]=1
              fi
            }
            crate2nixAddTargetEnv() {
              ${targetCase "$1" (
                jsonKind: name:
                let
                  s = targetSettings jsonKind name;
                in
                if !s.enable then
                  ":"
                else
                  lib.concatStringsSep "\n" (
                    [ ":" ]
                    ++ lib.mapAttrsToList (n: v: "crate2nixAddHookEnv ${n} ${lib.escapeShellArg v}") (envForHooks s.env)
                  )
              )}
            }
            crate2nixSelected=$(${selectTests})
            while read -r crate2nixFile crate2nixKind crate2nixName <&3; do
              [ -n "$crate2nixFile" ] || continue
              crate2nixAddTargetEnv "$crate2nixKind/$crate2nixName"
            done 3<<<"$crate2nixSelected"
            ${lib.optionalString runDoctests ''
              if [ -x ${drv.doctest}/bin/run-doctests ]; then
                crate2nixAddTargetEnv ${lib.escapeShellArg "doc/${docName}"}
              fi
            ''}
            for crate2nixVar in "''${!crate2nixConflicts[@]}"; do
              unset "crate2nixHookEnv[$crate2nixVar]"
            done
            ${lib.concatStrings (
              lib.mapAttrsToList (n: v: ''
                if [ -n "''${crate2nixConflicts[${n}]+set}" ]; then crate2nixHookEnv[${n}]=${lib.escapeShellArg v}; fi
              '') (envForHooks run."*".env)
            )}
            for crate2nixVar in "''${!crate2nixHookEnv[@]}"; do
              if [ -n "''${!crate2nixVar+set}" ]; then
                crate2nixOldEnv[$crate2nixVar]=''${!crate2nixVar}
              fi
            done
            # Both leave the variables alone that a hook changed.
            crate2nixSetHookEnv() {
              for crate2nixVar in "''${!crate2nixHookEnv[@]}"; do
                if [ -z "''${crate2nixChangedEnv[$crate2nixVar]+set}" ]; then
                  export "$crate2nixVar=''${crate2nixHookEnv[$crate2nixVar]}"
                fi
              done
            }
            crate2nixResetHookEnv() {
              for crate2nixVar in "''${!crate2nixHookEnv[@]}"; do
                if [ "''${!crate2nixVar-}" != "''${crate2nixHookEnv[$crate2nixVar]}" ]; then
                  crate2nixChangedEnv[$crate2nixVar]=1
                elif [ -n "''${crate2nixOldEnv[$crate2nixVar]+set}" ]; then
                  export "$crate2nixVar=''${crate2nixOldEnv[$crate2nixVar]}"
                else
                  unset -v "$crate2nixVar"
                fi
              done
            }

            crate2nixSetHookEnv
            runHook preCheck
            # Each test only gets the `env` of its target. The
            # `failureHooks` get the same as the others.
            crate2nixResetHookEnv
            failureHooks=(crate2nixSetHookEnv "''${failureHooks[@]}")

          ''
          + script
          + ''

            failureHooks=("''${failureHooks[@]:1}")
            crate2nixSetHookEnv
            runHook postCheck
            crate2nixResetHookEnv
          '';
      # Checks `namedTargets`, before anything runs. Not with `only`, where
      # just the selected targets matter, which are checked at the end.
      checkNamedTargets =
        let
          checks = lib.concatMap (
            jsonKind:
            let
              kind = configKinds.${jsonKind};
              recorded = (recordedTestTargets crateConfig).${kind};
            in
            lib.mapAttrsToList (
              name: layers:
              "crate2nixCheckTarget ${
                lib.escapeShellArgs [
                  jsonKind
                  name
                  (lib.concatMapStringsSep ", " (layer: "`${layer}.test.run.${kind}.${name}`") layers)
                  (lib.optionalString (lib.elem name recorded) "recorded")
                ]
              }\n"
            ) (lib.filterAttrs (name: _: (targetSettings jsonKind name).enable) (namedTargets.${kind} or { }))
          ) testKinds;
        in
        lib.optionalString (only == null && compareGroups == null && checks != [ ]) ''
          # The targets with settings of their own in crate2nixConfig's
          # `crates.<key>.test.run` exist.
          crate2nixCheckTarget() {
            local targets="" reason="" has="It has no targets of this kind."
            if [ "$1" != doc ]; then
              targets=$(jq -r --arg kind "$1" '.[] | select(.kind == $kind) | .name' ${drv}/tests.json)
            ${lib.optionalString runDoctests ''
              elif [ -x ${drv.doctest}/bin/run-doctests ]; then
                targets=${lib.escapeShellArg docName}
            ''}fi
            if grep -qxF -e "$2" <<<"$targets"; then
              return
            fi
            if [ -n "$targets" ]; then
              has="Its targets of this kind: ''${targets//$'\n'/, }."
            fi
            if [ -n "$4" ]; then
              case "$1" in
                lib) reason="because the crate has no library" ;;
                doc) reason="because the crate has no library or the library has doctest = false" ;;
                bin) reason="e.g. because its required-features aren't enabled" ;;
                test) reason="e.g. because buildRustCrate names it after its file in tests/" ;;
              esac
              echo "crate2nix: warning: $3 in crate2nixConfig has no effect: this test build of ${crate.crateName} doesn't have the target, $reason. $has" | tee -a $out >&2
            else
              echo "crate2nix: error: $3 in crate2nixConfig: the test build of ${crate.crateName} has no such target. $has" >&2
              crate2nixUnknownTarget=1
            fi
          }
          crate2nixUnknownTarget=""
          ${lib.concatStrings checks}if [ -n "$crate2nixUnknownTarget" ]; then
            exit 1
          fi

        '';
      # The `inputs` of the settings of the selected kinds.
      runInputs = lib.optionals (run != null && compareGroups == null) (
        run."*".inputs
        ++ lib.optionals (extraRun != null) extraRun.inputs
        ++ lib.concatMap (
          jsonKind: lib.concatMap (s: s.inputs) (builtins.attrValues (ownSettings jsonKind))
        ) testKinds
      );
      script = ''
        set -e
        export RUST_BACKTRACE=1
        # Like cargo test: the crate's directory, where the tests run.
        export CARGO_MANIFEST_DIR=$PWD
        # insta: the paths of the test files are relative to the crate's
        # directory (without it, insta runs `cargo metadata`, which isn't
        # there), and no new snapshots, as on CI: a mismatch fails with the
        # diff. `env` of `test.run` and `runTests` override both.
        export INSTA_WORKSPACE_ROOT=''${INSTA_WORKSPACE_ROOT:-$PWD}
        export INSTA_UPDATE=''${INSTA_UPDATE:-no}

        # The log, also if no test is selected.
        touch $out

        # build outputs
        testRoot=target/debug
        mkdir -p $testRoot

        # executables of the crate
        # we copy to prevent std::env::current_exe() to resolve to a store location
        ${
          if binariesFromTestBuild then
            ''
              # (those of the test build)
              for i in ${drv}/bin/*; do
                cp -r "$i" "$testRoot"
              done''
          else
            ''
              for i in ${crate}/bin/*; do
                cp -r "$i" "$testRoot"
              done''
        }
        chmod +w -R .

      ''
      + (
        if run == null then
          ''
            # The test executables of the selected kinds, see tests.json.
            selected=$(jq -r --argjson kinds ${lib.escapeShellArg (builtins.toJSON testKinds)} \
              'to_entries[] | select(.value.kind as $k | $kinds | index($k)) | .key' \
              ${drv}/tests.json)

            # The test executables are named <name>-<hash>, like cargo
            # names them, so they don't collide with the executables of
            # the crate.
            for file in $selected; do
              f=$testRoot/$file
              cp ${drv}/tests/$file $f
              ${testCommand}
            done
          ''
        else
          ''
            # The test executables of the selected kinds, see tests.json,
            # each with the settings of its target.
            selected=$(${selectTests})

            # After `env` and `preRun`, which may set `f` and `out` (e.g.
            # `for f in fixtures/*`), only `$crate2nixTest` (the same as `$f`)
            # and `$crate2nixLog` are used.
            crate2nixLog=$out
            crate2nixRan=""
            ${lib.optionalString groupCommands ''
              # The group: its commands run once, around all its tests.
              crate2nixGroupDone=$PWD/target/crate2nix-group-done
              (
              ${
                lib.concatStrings (
                  lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg (testRunEnvValue v)}\n") group.env
                )
              }${group.preRun}
              set -eo pipefail
              testRoot=target/debug
              out=$crate2nixLog
              selected=$(${selectTests})
            ''}${lib.optionalString usesNextest nextestSetup}# On file descriptor 3, so that the tests don't read it.
            while read -r file kind name <&3; do
              [ -n "$file" ] || continue
              f=$testRoot/$file
              crate2nixTest=$f
              cp ${drv}/tests/$file $f
              ${
                let
                  libtest = flags: "\"$crate2nixTest\" $testCrateFlags ${lib.escapeShellArgs flags}";
                in
                targetCase "$kind/$name" (
                  jsonKind: name:
                  let
                    s = targetSettings jsonKind name;
                  in
                  if s.enable && s.engine == "nextest" && jsonKind != "doc" then
                    nextestTarget jsonKind name
                  else
                    runTargetWith libtest jsonKind name
                )
              }
            done 3<<<"$selected"
          ''
          + lib.optionalString usesNextest (if compareGroups == null then nextestFinish else nextestCompare)
          + lib.optionalString groupCommands ''
            touch "$crate2nixGroupDone"
            ${group.postRun}
            )
            crate2nixGroupCode=$?
            if [ "$crate2nixGroupCode" != 0 ]; then
              exit "$crate2nixGroupCode"
            fi
            # E.g. after `exit 0` in `preRun`.
            if [ ! -e "$crate2nixGroupDone" ]; then
              echo "crate2nix: error: \`preRun\` of a group of tests of ${testCrate.crateName} ended before the tests ran" >&2
              exit 1
            fi
          ''
      )
      + lib.optionalString runDoctests (
        if run == null then
          ''

            # The documentation tests, with rustdoc --test. Without a
            # library, there is no runner.
            f=${drv.doctest}/bin/run-doctests
            if [ -x "$f" ]; then
              ${testCommandFor doctestCommand}
            fi
          ''
        else
          ''

            # The documentation tests, with rustdoc --test. Without a
            # library, there is no runner.
            f=${drv.doctest}/bin/run-doctests
            crate2nixTest=$f
            kind=doc
            name=${lib.escapeShellArg docName}
            if [ -x "$f" ]; then
              ${runTargetCase (
                flags:
                doctestCommandWith "\"$crate2nixTest\"" (
                  lib.concatMapStrings (flag: " --test-args ${lib.escapeShellArg flag}") flags
                )
              )}
            fi
          ''
      )
      # With `only`: every selected target ran.
      + lib.optionalString (only != null) ''

        for target in ${lib.escapeShellArgs only}; do
          case " $crate2nixRan " in
            *" $target "*) ;;
            *)
              echo "The selected test target $target is not among the test executables (tests.json) of the kinds ${lib.concatStringsSep ", " testKinds}" >&2
              exit 1
              ;;
          esac
        done
      '';
      # See `asScript`. On the platform of the tests.
      runScript = testPkgs.writeShellScript name ''
        # As stdenv: a failing test in `cmd | tee` fails the script.
        set -eo pipefail
        export PATH=${
          lib.makeBinPath (
            [
              testPkgs.coreutils
              testPkgs.jq
              testPkgs.gnugrep
              testPkgs.gnused
            ]
            ++ runInputs
            ++ testInputs
          )
        }''${PATH:+:$PATH}
        crate2nixWork=$(mktemp -d)
        trap 'chmod -R u+w "$crate2nixWork"; rm -rf "$crate2nixWork"' EXIT
        cp -r ${testCrate.src or crate.src} "$crate2nixWork/source"
        chmod -R u+w "$crate2nixWork/source"
        cd "$crate2nixWork/source"
        # The log, as in the derivation.
        out=$crate2nixWork/log
        testCrateFlags=${lib.escapeShellArg (lib.concatStringsSep " " testCrateFlags)}
        ${script}
      '';
    in
    if asScript then
      runScript
    else
      testPkgs.stdenvNoCC.mkDerivation (
        {
          inherit name;

          # The tests run in the source that they are compiled from: that of
          # the test graph, e.g. with crate2nixConfig's `test.build.src` (with
          # fixtures only for the tests). Without it, the same as `crate`'s.
          src = testCrate.src or crate.src;

          inherit testCrateFlags;

          dontInstall = true;

          nativeBuildInputs = [ testPkgs.buildPackages.jq ] ++ runInputs;

          buildInputs = testInputs;

          passthru = {
            # The test executables, as `testBuildOnly` builds them (with
            # `"doc"`, plus the `doctest` output).
            testCrate = drv;
          };

        }
        // (
          if inCheckPhase then
            {
              dontConfigure = true;
              dontBuild = true;
              doCheck = true;
              checkPhase = checkNamedTargets + checkPhaseWithHooks;
            }
          else
            { buildPhase = script; }
        )
        // lib.optionalAttrs runDoctests {
          # Like cargo, the flags for the test executables also go to the
          # documentation tests.
          doctestFlags = lib.concatMap (flag: [
            "--test-args"
            flag
          ]) testCrateFlags;
        }
      );

  /*
    Returns a crate which depends on successful test execution
    of crate given as the second argument.

    testKinds: the kinds of test executables to run, as in tests.json
      ("lib", "bin", "test"), see selectedTestKinds
    crateConfig: the config of the crate, for its binary targets
    testCrateFlags: list of flags to pass to the test exectuable
    testInputs: list of packages that should be available during test execution
    manifestDirInStore: see `crateTestBuild`
    testPkgs: see `testRun`
  */
  crateWithTest =
    {
      crate,
      testCrate,
      crateConfig ? { },
      testKinds ? selectedTestKinds true,
      testCrateFlags,
      testInputs,
      testPreRun,
      testPostRun,
      manifestDirInStore ? false,
      testPkgs ? pkgs,
      canRun ? stdenv.buildPlatform.canExecute stdenv.hostPlatform,
    }:
    assert builtins.typeOf testKinds == "list";
    assert builtins.typeOf testCrateFlags == "list";
    assert builtins.typeOf testInputs == "list";
    assert builtins.typeOf testPreRun == "string";
    assert builtins.typeOf testPostRun == "string";
    let
      test = testRun {
        inherit
          crate
          testCrate
          crateConfig
          testKinds
          testCrateFlags
          testInputs
          testPreRun
          testPostRun
          manifestDirInStore
          testPkgs
          ;
      };
    in
    testPkgs.runCommand "${crate.name}-linked"
      {
        inherit (crate) outputs crateName meta;
        passthru = (crate.passthru or { }) // {
          inherit test;
        };
      }
      (
        lib.optionalString canRun ''
          echo tested by ${test}
        ''
        + ''
          ${lib.concatMapStringsSep "\n" (output: "ln -s ${crate.${output}} ${"$"}${output}") crate.outputs}
        ''
      );

  /*
    Whether `crateOverrides` are nixpkgs' `defaultCrateOverrides`, as
    `callPackage` passes them for the `defaultCrateOverrides` argument of
    Cargo.nix.

    When cross-compiling, nixpkgs releases up to 25.05 "splice" the attribute
    sets that `callPackage` passes: `defaultCrateOverrides` is then a copy of
    `pkgs.defaultCrateOverrides`, with copies of its functions, which no longer
    compare equal to the original. It is the value of
    `pkgs.__splicedPackages`, though.

    Wrapped, so that `==` compares the sets by identity first instead of
    forcing every override.
  */
  isNixpkgsDefaultCrateOverrides = crate2nixConfigLib.isNixpkgsDefaultCrateOverrides pkgs;

  /*
    The name of the cargo profile that builds use unless they choose another
    one: `cargoProfile`, or "release"/"dev" depending on the deprecated
    `release` argument.
  */
  defaultCargoProfile =
    if cargoProfile != null then
      cargoProfile
    else if release then
      "release"
    else
      "dev";

  /*
    The name of the cargo profile that the test builds use unless they
    choose another one: `testCargoProfile`, or `defaultCargoProfile`.
    `graphCargoProfile` uses "test" for "dev", like cargo.
  */
  defaultTestCargoProfile =
    assert lib.assertMsg (
      testCargoProfile == null || builtins.isString testCargoProfile
    ) "crate2nix: testCargoProfile must be null or a string, got: ${builtins.typeOf testCargoProfile}";
    if testCargoProfile != null then testCargoProfile else defaultCargoProfile;

  # The default profile of the builds (`runTests = false`) or of the test
  # builds (`runTests = true`).
  defaultCargoProfileFor =
    runTests: if runTests then defaultTestCargoProfile else defaultCargoProfile;

  /*
    The profile (see `graphCargoProfile`) of the graph that the examples
    (`kind = "example"`) or the benchmarks (`"bench"`) of the workspace
    members are built in: the examples with that of `build`, the
    benchmarks with `benchCargoProfile`, which applies the profiles like
    `testCargoProfile`, or with that of `build` if it is null. Like cargo,
    the benchmarks ignore `panic`. Neither gets the settings of `test.build`
    (`forTests`).
  */
  targetsCargoProfile =
    kind:
    assert lib.assertMsg (benchCargoProfile == null || builtins.isString benchCargoProfile)
      "crate2nix: benchCargoProfile must be null or a string, got: ${builtins.typeOf benchCargoProfile}";
    (
      if kind == "bench" && benchCargoProfile != null then
        graphCargoProfile {
          name = benchCargoProfile;
          runTests = false;
          apply = cargoProfilesApply true;
        }
      else
        graphCargoProfile {
          name = defaultCargoProfile;
          runTests = false;
        }
    )
    // {
      unwind = kind == "bench";
      forTests = false;
    };

  /*
    Cargo's built-in settings of the root profiles, which
    `profilesFromCargoToml` leaves out. With `cargoProfileDefaults = true`,
    a profile starts with the settings of the root profile it is derived
    from. `codegen-units` and `strip` are left out: their defaults are
    computed in `crateCargoProfileAttrs` and `cargoProfileRustcOpts`.
    `split-debuginfo` is left out, so that rustc's platform default applies,
    `incremental` since Nix builds are never incremental.
  */
  cargoBuiltinProfiles = {
    dev = {
      opt-level = 0;
      debug = true;
      debug-assertions = true;
      overflow-checks = true;
      lto = false;
      panic = "unwind";
      rpath = false;
    };
    release = {
      opt-level = 3;
      debug = false;
      debug-assertions = false;
      overflow-checks = false;
      lto = false;
      panic = "unwind";
      rpath = false;
    };
  };

  # The `[profile]` table of the `.cargo/config.toml` settings that apply.
  dotCargoConfigProfiles =
    if dotCargoConfig == null || dotCargoConfig == false then
      { }
    else
      dotCargoConfigLib.tableOf "profile" dotCargoConfigResolved.settings;

  /*
    Whether builds apply the cargo profiles unless they choose a profile
    themselves (`.override { cargoProfile = ...; }`): `applyCargoProfiles`
    if it is not null, otherwise whether profiles are asked for with
    `cargoProfile`, `cargoProfiles` or the `[profile.*]` settings of
    `.cargo/config.toml` (`dotCargoConfig`).
  */
  cargoProfilesApplyByDefault = cargoProfilesApply false;

  /*
    `cargoProfilesApplyByDefault` for the builds (`runTests = false`) or the
    test builds (`runTests = true`), which `testCargoProfile` also turns
    them on for.
  */
  cargoProfilesApplyByDefaultFor = runTests: cargoProfilesApplyFor runTests false;

  # `cargoProfilesApply` for the builds or the test builds (`runTests`).
  cargoProfilesApplyFor =
    runTests: cargoProfileChosen:
    cargoProfilesApply (cargoProfileChosen || (runTests && testCargoProfile != null));

  # `applyCargoProfiles`, checked together with `cargoProfileDefaults`.
  checkedApplyCargoProfiles =
    assert lib.assertMsg (builtins.elem applyCargoProfiles [
      null
      true
      false
    ]) "crate2nix: applyCargoProfiles must be null, true or false";
    assert lib.assertMsg (builtins.isBool cargoProfileDefaults)
      "crate2nix: cargoProfileDefaults must be true or false";
    applyCargoProfiles;

  # Whether a build applies the cargo profiles. `cargoProfileChosen`: whether
  # the build chooses its profile itself.
  cargoProfilesApply =
    cargoProfileChosen:
    if checkedApplyCargoProfiles != null then
      checkedApplyCargoProfiles
    else
      cargoProfileChosen || cargoProfile != null || cargoProfiles != { } || dotCargoConfigProfiles != { };

  /*
    Settings merged over the profiles from Cargo.toml, in this order. Each has
    the structure of the `[profile]` table of Cargo.toml as parsed by
    `builtins.fromTOML`. Profiles from cargo configuration files belong before
    `cargoProfiles`.
  */
  cargoProfileOverlays = [
    # The profiles of .cargo/config.toml with `cargoProfiles` merged over
    # them, as one overlay: a profile that only the config defines then
    # starts with the settings of its parent including `cargoProfiles`.
    (dotCargoConfigLib.mergeSettings (dotCargoConfigLib.tableOf "profile" dotCargoConfigResolved.settings) cargoProfiles)
  ];

  /*
    The effective settings of all cargo profiles by name: the profiles from
    Cargo.toml (fully resolved by `crate2nix generate`) with
    `cargoProfileOverlays` merged over them.
  */
  resolvedCargoProfiles = lib.foldl' mergeCargoProfiles profilesFromCargoToml cargoProfileOverlays;

  /*
    Merges `overlay` (with the structure of the `[profile]` table of
    Cargo.toml) over the resolved `profiles`, one setting at a time. A profile
    that is only in `overlay` needs `inherits`, and starts with the merged
    settings of the profile it inherits from. As `profiles` are already
    resolved, changes to a profile don't propagate to the profiles of
    `profiles` that inherit from it.
  */
  mergeCargoProfiles =
    profiles: overlay:
    let
      merged =
        profiles
        // lib.mapAttrs (
          name: settings:
          let
            parent =
              if profiles ? ${name} then
                profiles.${name}
              else if settings ? inherits then
                merged.${settings.inherits}
                  or (throw "crate2nix: cargo profile `${name}` inherits from `${settings.inherits}`, which is not defined")
              else
                throw "crate2nix: cargo profile `${name}` is not in Cargo.toml and has no `inherits`";
          in
          # A profile from Cargo.toml keeps its resolved `inherits`.
          lib.recursiveUpdate parent (
            if profiles ? ${name} then builtins.removeAttrs settings [ "inherits" ] else settings
          )
        ) overlay;
    in
    merged;

  # The built-in profile ("dev" or "release") that the profile `name` of
  # `profiles` is derived from.
  cargoProfileRoot =
    profiles: name:
    if name == "dev" || name == "release" then
      name
    else
      cargoProfileRoot profiles (
        profiles.${name}.inherits or (throw "crate2nix: cargo profile `${name}` has no `inherits`")
      );

  /*
    The cargo profile settings that crate2nix applies per crate: in the
    profile, its `build-override` section and its `package.<name>` sections
    (see the table in the docs, profiles.md).

    Only the settings of these lists reach the code that turns settings into
    flags: `graphCargoProfile` drops the others from the profile and from its
    `build-override` and `package` sections, and so does
    `crateCargoProfileSettings` for the settings of a crate. So a setting that crate2nix starts to apply has no effect until
    it is listed here, and then it also no longer gives the warning of
    `ignoredCargoProfileSettingsWarnings`, and a difference in
    `build-override` gives the build-time crates their own graph
    (`separateHostCargoProfile`). The tests check that each of them changes
    the flags.
  */
  cargoProfileCrateKeys = [
    "opt-level"
    "debug"
    "strip"
    "split-debuginfo"
    "debug-assertions"
    "overflow-checks"
    "codegen-units"
    "rpath"
    "rustflags"
  ];

  /*
    The settings that crate2nix applies, or uses, only for the whole profile:
    like cargo, `lto` and `panic` apply to all crates (cargo rejects them in
    `package` and `build-override` sections). See `cargoProfileCrateKeys`.
  */
  cargoProfileOnlyKeys = [
    "lto"
    "panic"
    "inherits"
    "package"
    "build-override"
  ];

  # `attrs` with only the attributes named in `keys`.
  onlyAttrs = keys: attrs: lib.filterAttrs (key: _: builtins.elem key keys) attrs;

  /*
    Warnings for the settings of the resolved cargo profile `name` that
    crate2nix doesn't apply, such as `trim-paths`: keys of the profile, of
    its `build-override` section and of its `package.<name>` sections that
    aren't in `cargoProfileCrateKeys` or `cargoProfileOnlyKeys`.
    `incremental` gives no warning: Nix builds are never incremental, and
    cargo turns it on by default for `dev`.
  */
  ignoredCargoProfileSettingsWarnings =
    name: settings:
    let
      sectionKeys = cargoProfileCrateKeys ++ [ "incremental" ];
      profileKeys = sectionKeys ++ cargoProfileOnlyKeys;
      ignored =
        known: path: section:
        map (key: "crate2nix: cargo profile setting ${path}.${key} is not applied by crate2nix, ignored.") (
          builtins.filter (key: !(builtins.elem key known)) (builtins.attrNames section)
        );
      tableOf = key: if builtins.isAttrs (settings.${key} or null) then settings.${key} else { };
      packages = lib.filterAttrs (_: builtins.isAttrs) (tableOf "package");
    in
    ignored profileKeys "profile.${name}" settings
    ++ ignored sectionKeys "profile.${name}.build-override" (tableOf "build-override")
    ++ lib.concatMap (
      spec: ignored sectionKeys "profile.${name}.package.\"${spec}\"" packages.${spec}
    ) (builtins.attrNames packages);

  /*
    `true`, after printing the warnings of
    `ignoredCargoProfileSettingsWarnings` for the profile, by profile name:
    as attributes are evaluated once, each warning is printed once, however
    many crates and graphs use the profile.
  */
  cargoProfilesWarned = lib.mapAttrs (
    name: settings:
    dotCargoConfigLib.withWarnings (ignoredCargoProfileSettingsWarnings name settings) true
  ) resolvedCargoProfiles;

  /*
    The profile for building a crate graph with the profile `name`, as
    `{ name; apply; settings; release; unwind; }`:

    * `name`: the profile that is actually used. Like cargo, tests are built
      with `test` instead of `dev`.
    * `apply`: whether the profile's settings turn into flags (see
      `cargoProfilesApply`). If not, `settings` is empty and the crates are
      built like before crate2nix supported profiles: only `release` is
      passed on.
    * `settings`: its effective settings that crate2nix applies (see
      `cargoProfileCrateKeys`), keyed like in Cargo.toml: those
      from Cargo.toml and the overlays, over cargo's built-in defaults
      (`cargoBuiltinProfiles`) with `cargoProfileDefaults = true`, otherwise
      over the built-in `debug-assertions` and `overflow-checks` only: rustc
      derives them from the optimization level, so that an `opt-level`
      setting would change them.
    * `release`: whether it is derived from `release` (passed on to
      `buildRustCrate`, which sets e.g. `PROFILE` for build scripts from it).
    * `unwind`: whether to ignore `panic`, as cargo does for tests.
  */
  graphCargoProfile =
    {
      name,
      runTests,
      apply ? cargoProfilesApplyByDefault,
    }:
    let
      profiles = resolvedCargoProfiles;
      effectiveName = if runTests && name == "dev" then "test" else name;
      root = cargoProfileRoot profiles effectiveName;
    in
    assert lib.assertMsg (builtins.isString name)
      "crate2nix: the cargo profile must be a string, got: ${builtins.typeOf name}";
    if !apply then
      {
        inherit name apply;
        settings = { };
        # Without resolving the profiles for the built-in ones.
        release =
          if name == "release" then
            true
          else if name == "dev" then
            false
          else
            assert lib.assertMsg (profiles ? ${name})
              "crate2nix: unknown cargo profile `${name}`, known profiles: ${lib.concatStringsSep ", " (builtins.attrNames profiles)}";
            cargoProfileRoot profiles name == "release";
        unwind = runTests;
      }
    else
      assert lib.assertMsg (profiles ? ${effectiveName})
        "crate2nix: unknown cargo profile `${effectiveName}`, known profiles: ${lib.concatStringsSep ", " (builtins.attrNames profiles)}";
      assert cargoProfilesWarned.${effectiveName};
      {
        name = effectiveName;
        inherit apply;
        # Only the settings that crate2nix applies, also in the
        # `build-override` and `package` sections, see
        # `cargoProfileCrateKeys`.
        settings =
          let
            settings = onlyAttrs (cargoProfileCrateKeys ++ cargoProfileOnlyKeys) (
              (
                if cargoProfileDefaults then
                  cargoBuiltinProfiles.${root}
                else
                  {
                    inherit (cargoBuiltinProfiles.${root}) debug-assertions overflow-checks;
                  }
              )
              // profiles.${effectiveName}
            );
            # Values that aren't sections stay, for the errors they give.
            crateSection =
              section: if builtins.isAttrs section then onlyAttrs cargoProfileCrateKeys section else section;
          in
          settings
          // lib.optionalAttrs (settings ? build-override) {
            build-override = crateSection settings.build-override;
          }
          // lib.optionalAttrs (builtins.isAttrs (settings.package or null)) {
            package = lib.mapAttrs (_: crateSection) settings.package;
          };
        release = root == "release";
        unwind = runTests;
      };

  /*
    Whether the crates built for the build platform (build dependencies,
    proc-macros and their dependencies) need other flags than the ones built
    for the target with `profile`, even when compiling natively: because of a
    `build-override` section with settings that crate2nix applies
    (`cargoProfileCrateKeys`), or because they always unwind.
  */
  separateHostCargoProfile =
    profile:
    let
      settings = profile.settings;
      buildOverride = onlyAttrs cargoProfileCrateKeys (settings.build-override or { });
    in
    lib.any (key: (settings.${key} or null) != buildOverride.${key}) (builtins.attrNames buildOverride)
    || (!profile.unwind && (settings.panic or "unwind") == "abort");

  /*
    The profile settings for the crate `packageId` from `profile`: the
    settings of the profile, its `build-override` section if the crate is
    built for the build platform (`forHost`), `package."*"` if it is not a
    workspace member and `package.<name>` for it, in this order. Only the
    settings in `cargoProfileCrateKeys`.
  */
  crateCargoProfileSettings =
    {
      profile,
      forHost,
      packageId,
      crateConfig,
    }:
    let
      settings = profile.settings;
      packages = settings.package or { };
      inherit (crateConfig) crateName version;
      matches =
        spec: spec == crateName || spec == "${crateName}:${version}" || spec == "${crateName}@${version}";
      specs = builtins.filter matches (builtins.attrNames packages);
      isMember = builtins.elem packageId workspaceMemberIds;
    in
    onlyAttrs cargoProfileCrateKeys (
      settings
      // lib.optionalAttrs forHost (settings.build-override or { })
      // lib.optionalAttrs (!isMember) (packages."*" or { })
      // lib.optionalAttrs (specs != [ ]) packages.${builtins.head specs}
    );

  # Whether the cargo `debug` setting turns on debug info.
  cargoDebugIsOn =
    debug:
    !(builtins.elem debug [
      false
      0
      "0"
      "none"
    ]);

  /*
    The `rustc` flags for the profile settings `settings` (see
    `crateCargoProfileSettings`) that apply to all kinds of crates.
    `profileSettings` are the settings of the whole profile, for cargo's
    default of `strip` (only with `cargoProfileDefaults = true`).

    `rustflags` go where cargo puts them: after `opt-level` and `debug`,
    before `debug-assertions` and `overflow-checks`.
  */
  cargoProfileRustcOpts =
    { settings, profileSettings }:
    let
      onOff = value: if value then "on" else "off";
      debug = settings.debug or null;
      rustflags = settings.rustflags or [ ];
      # Like cargo, strip debug info if no crate has any.
      debugOff = lib.all (settings: !(cargoDebugIsOn (settings.debug or false))) (
        [
          profileSettings
          (profileSettings.build-override or { })
        ]
        ++ builtins.attrValues (profileSettings.package or { })
      );
      strip =
        let
          value = settings.strip or (if cargoProfileDefaults && debugOff then "debuginfo" else "none");
        in
        if value == true then
          "symbols"
        else if value == false then
          "none"
        else
          value;
    in
    assert lib.assertMsg (
      builtins.isList rustflags && builtins.all builtins.isString rustflags
    ) "crate2nix: the `rustflags` of a cargo profile must be a list of strings";
    lib.optional (settings ? opt-level) "-C opt-level=${toString settings.opt-level}"
    ++
      lib.optional (debug != null)
        "-C debuginfo=${
          if debug == true then
            "2"
          else if debug == false then
            "0"
          else
            toString debug
        }"
    ++ rustflags
    ++ lib.optional (
      settings ? debug-assertions
    ) "-C debug-assertions=${onOff settings.debug-assertions}"
    ++ lib.optional (settings ? overflow-checks) "-C overflow-checks=${onOff settings.overflow-checks}"
    ++ lib.optional (settings ? split-debuginfo) "-C split-debuginfo=${settings.split-debuginfo}"
    ++ lib.optional (strip != "none") "-C strip=${strip}"
    ++ lib.optional (settings.rpath or false) "-C rpath";

  /*
    The `buildRustCrate` arguments for building the crate `packageId` with
    `profile` (see `graphCargoProfile`): `release`, `codegenUnits` (unless
    left to `buildRustCrate`), `extraRustcOpts` and
    `extraRustcOptsForBuildRs`.

    With `cargoProfileDefaults = false`, only settings of the profile (and
    the built-in `debug-assertions` and `overflow-checks`, see
    `graphCargoProfile`) turn into flags: no `codegenUnits` without
    `codegen-units`, and no `-C embed-bitcode=no`, which cargo adds without
    LTO but which breaks `-C lto` added by crate overrides or crate2nixConfig.

    `forHost` tells whether the crate is built for the build platform, i.e.
    `build-override` applies. `isTestRoot` tells whether the crate is the one
    whose tests are built.
  */
  crateCargoProfileAttrs =
    {
      profile,
      forHost,
      packageId,
      crateConfig,
      isTestRoot,
    }:
    let
      profileSettings = profile.settings;
      settings = crateCargoProfileSettings {
        inherit
          profile
          forHost
          packageId
          crateConfig
          ;
      };
      buildScriptSettings = crateCargoProfileSettings {
        inherit profile packageId crateConfig;
        forHost = true;
      };
      # Cargo's default, 16, only with `cargoProfileDefaults`; otherwise
      # buildRustCrate's.
      hasCodegenUnits = settings: cargoProfileDefaults || settings ? codegen-units;
      codegenUnits = settings: settings.codegen-units or 16;
      # Cargo builds without embedded LLVM bitcode where no LTO needs it.
      embedBitcodeNo = lib.optional cargoProfileDefaults "-C embed-bitcode=no";

      # Cargo doesn't allow `lto` and `panic` in `package` and
      # `build-override` sections, so they are the same for all crates.
      # null if the profile doesn't set it.
      lto = profileSettings.lto or null;
      ltoOff = builtins.elem lto [
        "off"
        "n"
        "no"
      ];
      crateTypes = crateConfig.type or [ "lib" ];
      # Whether the crate links an artifact that LTO can be applied to.
      linksFinalArtifact =
        !(crateConfig.procMacro or false)
        && (
          isTestRoot
          || (crateConfig.crateBin or [ ]) != [ ]
          || lib.any (
            t:
            builtins.elem t [
              "cdylib"
              "staticlib"
              "bin"
            ]
          ) crateTypes
        );
      # rustc rejects `-C lto` for a `dylib`, and when building an rlib
      # together with a `cdylib` or `staticlib`.
      ltoCompatible =
        !(builtins.elem "dylib" crateTypes)
        && !(
          lib.any (
            t:
            builtins.elem t [
              "lib"
              "rlib"
            ]
          ) crateTypes
          && lib.any (
            t:
            builtins.elem t [
              "cdylib"
              "staticlib"
            ]
          ) crateTypes
        );
      applyLto = linksFinalArtifact && ltoCompatible;
      ltoOpts =
        if lto == null then
          [ ]
        else if lto == false then
          # No LTO across crates, which is also what rustc does without
          # `-C lto`. Like cargo, don't embed LLVM bitcode, but only with
          # `cargoProfileDefaults`: `-C lto` from a crate override needs it.
          embedBitcodeNo
        else if ltoOff then
          # Like cargo, also for libraries, so that they don't get rustc's
          # thin local LTO either. Unlike cargo, also for crates built for the
          # build platform, so that they can share derivations with the
          # crates built for the target.
          embedBitcodeNo ++ lib.optional (!(crateConfig.procMacro or false)) "-C lto=${lto}"
        else
          lib.optional applyLto (if lto == true then "-C lto" else "-C lto=${lto}");

      panicOpts = lib.optional (
        !forHost && !profile.unwind && (profileSettings.panic or "unwind") == "abort"
      ) "-C panic=abort";
    in
    if !profile.apply then
      {
        inherit (profile) release;
        extraRustcOpts = [ ];
        extraRustcOptsForBuildRs = [ ];
      }
    else
      {
        inherit (profile) release;
        extraRustcOpts =
          cargoProfileRustcOpts { inherit settings profileSettings; } ++ ltoOpts ++ panicOpts;
        extraRustcOptsForBuildRs =
          cargoProfileRustcOpts {
            settings = buildScriptSettings;
            inherit profileSettings;
          }
          ++ lib.optional (hasCodegenUnits buildScriptSettings) "-C codegen-units=${toString (codegenUnits buildScriptSettings)}"
          ++ embedBitcodeNo;
      }
      // lib.optionalAttrs (hasCodegenUnits settings) { codegenUnits = codegenUnits settings; };

  # `buildRustCrateForPkgs`, with `crateOverrides` in place of the default
  # crate overrides when they differ from nixpkgs' `defaultCrateOverrides`:
  # the crate overrides of `buildRustCrateForPkgs` apply otherwise, e.g. ones
  # set with `pkgs.buildRustCrate.override { defaultCrateOverrides = ...; }`.
  buildRustCrateForPkgsWithOverrides =
    crateOverrides:
    if isNixpkgsDefaultCrateOverrides crateOverrides then
      buildRustCrateForPkgs
    else
      pkgs:
      (buildRustCrateForPkgs pkgs).override {
        defaultCrateOverrides = searchCrateInOverriddenSrc crateOverrides;
      };

  /*
    `crateOverrides` with each override changed so that one that replaces
    the `src` of a git crate, whose directory in its repository Cargo.nix
    records as `workspace_member`, without setting `workspace_member` gets
    `workspace_member = null`: `buildRustCrate` then searches the new `src`
    for the crate, as it did before Cargo.nix recorded the directory, e.g.
    for `src = "${attrs.src}/lib1"`. An override that sets `workspace_member`
    keeps it. (nixpkgs' `defaultCrateOverrides` don't replace `src`.)
  */
  /*
    `buildRustCrate` with `searchCrateInOverriddenSrc` applied to its own
    crate overrides, e.g. those of a `buildRustCrateForPkgs` like
    `pkgs: pkgs.buildRustCrate.override { defaultCrateOverrides = ...; }`,
    if it has the `.override` of `lib.makeOverridable` (nixpkgs' and
    crate2nix's `buildRustCrate`) and was given `defaultCrateOverrides`.
    Otherwise (nixpkgs' `defaultCrateOverrides`, which don't replace `src`,
    or a plain function), `buildRustCrate` as it is.
  */
  searchCrateInBuilderOverriddenSrc =
    buildRustCrate:
    if
      builtins.isAttrs buildRustCrate
      && buildRustCrate ? override
      # `.override` of `lib.makeOverridable` (`callPackage`), which also takes
      # a function of the previous arguments.
      && builtins.isAttrs buildRustCrate.override
      && lib.functionArgs buildRustCrate.override ? defaultCrateOverrides
    then
      buildRustCrate.override (
        args:
        lib.optionalAttrs (args ? defaultCrateOverrides) {
          defaultCrateOverrides = searchCrateInOverriddenSrc args.defaultCrateOverrides;
        }
      )
    else
      buildRustCrate;

  searchCrateInOverriddenSrc = builtins.mapAttrs (
    _: override: attrs:
    crate2nixConfigLib.searchCrateInNewSrc attrs (override attrs)
  );

  # A restricted overridable version of builtRustCratesWithFeatures.
  buildRustCrateWithFeatures =
    {
      packageId,
      features ? rootFeatures,
      crateOverrides ? defaultCrateOverrides,
      buildRustCrateForPkgsFunc ? null,
      # Build the test executables without running them (`crateTestBuild`).
      # `runTests` takes precedence.
      buildTests ? false,
      runTests ? false,
      testCrateFlags ? [ ],
      testInputs ? [ ],
      # Any command to run immediately before a test is executed.
      testPreRun ? "",
      # Any command run immediately after a test is executed.
      testPostRun ? "",
      # The cargo profile to build with, `defaultCargoProfile` if null.
      cargoProfile ? null,
    }:
    lib.makeOverridable
      (
        {
          features,
          crateOverrides,
          buildTests,
          runTests,
          testCrateFlags,
          testInputs,
          testPreRun,
          testPostRun,
          cargoProfile,
        }:
        let
          # Leave out buildRustCrateForPkgsFunc when it is the default, so
          # that builtRustCratesWithFeatures can share the crates of
          # workspace members.
          buildRustCrateForPkgsFuncArgs =
            if buildRustCrateForPkgsFunc != null then
              { inherit buildRustCrateForPkgsFunc; }
            # Wrapped, so that `==` compares the sets by identity first
            # instead of forcing every override.
            else if { o = crateOverrides; } == { o = defaultCrateOverrides; } then
              { }
            else
              { buildRustCrateForPkgsFunc = buildRustCrateForPkgsWithOverrides crateOverrides; };
          cargoProfileArgs = lib.optionalAttrs (cargoProfile != null) { inherit cargoProfile; };
          builtRustCrates = builtRustCratesWithFeatures (
            buildRustCrateForPkgsFuncArgs
            // cargoProfileArgs
            // {
              inherit packageId features;
              runTests = false;
            }
          );
          builtTestRustCrates = builtRustCratesWithFeatures (
            buildRustCrateForPkgsFuncArgs
            // cargoProfileArgs
            // {
              inherit packageId features;
              runTests = true;
            }
          );
          drv = builtRustCrates.crates.${packageId};
          testDrv = builtTestRustCrates.crates.${packageId};
          testKinds = selectedTestKinds runTests;
          crateConfig = crates.${packageId} or { };
          manifestDirInStore = testManifestDirInStore packageId;
          derivation =
            if testKinds != [ ] then
              crateWithTest {
                crate = drv;
                # The documentation tests need the `doctest` output of the
                # test build.
                testCrate =
                  if lib.elem "doc" testKinds then
                    requireBuildRustCrateFeature ''`"doc"` in `runTests` (doctests)'' "doctests" testDrv
                  else
                    testDrv;
                inherit
                  crateConfig
                  testKinds
                  testCrateFlags
                  testInputs
                  testPreRun
                  testPostRun
                  manifestDirInStore
                  ;
                testPkgs = rootPkgsOf packageId;
                canRun = canRunTestsOf packageId;
              }
            else if buildTests then
              crateTestBuild {
                testCrate = testDrv;
                inherit crateConfig manifestDirInStore;
              }
            else
              drv;
        in
        derivation
      )
      {
        inherit
          features
          crateOverrides
          buildTests
          runTests
          testCrateFlags
          testInputs
          testPreRun
          testPostRun
          cargoProfile
          ;
      };

  /*
    The checks of the workspace member `packageId` that crate2nixConfig
    enables (`checks.<name>.enable`), by name, built with `rootFeatures`:

    * `tests`: all its test executables (the unit tests of the library and
      the binaries, and the integration tests), run in one derivation, in
      its `checkPhase` (see `testRun`).
    * `doctests`: the documentation tests of its library (`rustdoc --test`), in
      the same way; needs crate2nix's buildRustCrate. With `tests`, both
      share one test build.
    * `clippy`: the member compiled once more with `clippy-driver`, with its
      lints uncapped and `checks.clippy.args`; needs crate2nix's
      buildRustCrate.
    * `clippyTests`, with `clippy` and `checks.clippy.tests`: the same for
      its test targets, in the test graph, as the test build of `tests`
      compiles them.
    * `docs`: its docs, as `doc` generates them, with its lints uncapped
      and `checks.docs.args`, see `memberDocsIn`; needs crate2nix's
      buildRustCrate.

    Never part of the member's `build`. Checks that run executables of the
    host platform are left out if the build platform can't run them. None
    without a crate2nixConfig, as in crate2nix 0.15.
  */
  memberChecks = packageId: (memberTesting packageId).checks;

  /*
    Whether the test build of the crate `packageId` is compiled with
    `CARGO_MANIFEST_DIR` in the store (see `crateTestBuild`): for local
    crates, unless crate2nixConfig's `test.manifestDirInStore` is `false`.
    Not for other crates, whose source in the store may be an archive. A
    crate2nix library without the option (see `interfaceVersion`) counts
    as `true`.
  */
  testManifestDirInStore =
    packageId:
    (crates.${packageId} or { }) ? localCrate
    && (
      !usesCrate2nixConfig || (crate2nixConfigResolved.testManifestDirInStoreFor or (_: true)) packageId
    );

  /*
    The package set that the root crate `packageId` (a workspace member that
    is built directly) is built for: `pkgs`, but `pkgs.buildPackages` for a
    proc-macro when cross-compiling, see `rootGraphOf`. Its tests run with
    this package set, too.
  */
  rootPkgsOf =
    packageId:
    if isCrossCompiling && (crates.${packageId} or { }).procMacro or false then
      pkgs.buildPackages
    else
      pkgs;

  # Whether the tests of the root crate `packageId` can run on the build
  # platform.
  canRunTestsOf =
    packageId:
    let
      rootStdenv = if isCrossCompiling then (rootPkgsOf packageId).stdenv else stdenv;
    in
    rootStdenv.buildPlatform.canExecute rootStdenv.hostPlatform;

  # `memberTesting packageId`'s `runTests`.
  memberRunTests = packageId: (memberTesting packageId).runTests;

  /*
    A program (`nix run`) that runs the test executables (lib, bins,
    integration) of the test build of the workspace member `packageId`
    outside of Nix, in the crate's directory in the user's checkout, e.g. to
    write snapshots there: with `CARGO_MANIFEST_DIR` set to that directory,
    `INSTA_WORKSPACE_ROOT` to it unless set, crate2nixConfig's `test.run`
    `inputs` and `test.run."*".env` (unless set). Its arguments go to each
    test executable; all run, also after a failure.

    The checkout is the first directory from `$PWD` upwards that has
    `Cargo.lock` and the crate at its path relative to `Cargo.nix`
    (`localCrate.relativePath`), or `CRATE2NIX_WORKSPACE_ROOT`.
  */
  memberTestRunner = packageId: (memberTesting packageId).testRunner;

  /*
    The examples (`kind = "example"`) or the benchmarks (`"bench"`) of the
    workspace member `packageId`, with crate2nixConfig's settings for them:
    `{ selected; settings; }`, where `selected` are those that Cargo.nix
    records (`examples`, `benches`) and `example.targets` or `bench.targets`
    doesn't disable, as buildRustCrate takes them, and `settings` those of
    `targetSettingsFor` in config.nix. A name in the settings of a
    `crates.<key>` layer that the crate doesn't have is an error. A
    Cargo.nix that doesn't record them (generated by an older crate2nix)
    gives none, with a warning.
  */
  memberTargetsOf =
    kind: packageId:
    let
      crateConfig = crates.${packageId};
      attribute = if kind == "example" then "examples" else "benches";
      what = if kind == "example" then "example" else "benchmark";
      recorded = crateConfig.${attribute} or null;
      settings =
        if usesCrate2nixConfig then
          crate2nixConfigResolved.targetSettingsFor kind packageId
        else
          {
            targets = { };
          }
          // lib.optionalAttrs (kind == "bench") {
            run."*" = {
              inputs = [ ];
              env = { };
              flags = [ ];
              preRun = "";
              postRun = "";
            };
          };
      names = map (t: t.name) recorded;
      configured =
        if usesCrate2nixConfig then crate2nixConfigResolved.targetNamesFor kind packageId else { };
      unknown = builtins.filter (name: !(lib.elem name names)) (builtins.attrNames configured);
      enabled = target: (settings.targets.${target.name} or { }).enable or true;
    in
    if recorded == null then
      lib.warn
        "crate2nix: the Cargo.nix of ${crateConfig.crateName} doesn't record its ${attribute}, so `${attribute}Build` builds none: regenerate it with crate2nix 0.16.0 or later."
        {
          selected = [ ];
          inherit settings;
        }
    else if unknown != [ ] then
      throw "crate2nix: ${
        lib.concatMapStringsSep ", " (
          name:
          "`${kind}.targets.${name}`${lib.optionalString (kind == "bench") " or `bench.run.${name}`"} in ${
            lib.concatMapStringsSep ", " (layer: "`${layer}`") configured.${name}
          }"
        ) unknown
      } of crate2nixConfig: ${crateConfig.crateName} has no such ${what} (it has: ${
        if names == [ ] then "none" else lib.concatStringsSep ", " names
      })"
    else
      {
        selected = builtins.filter enabled recorded;
        inherit settings;
      };

  /*
    The graph (see `builtRustCratesGraph`) that the examples (`kind =
    "example"`) or the benchmarks (`"bench"`) of the workspace member
    `packageId` are built in: with the features of its test build (with its
    dev-dependencies, as with cargo) and the profile `targetsCargoProfile`.
    With featureUnification = "workspace" or "metadata", one graph for all
    members.
  */
  memberTargetsGraph =
    kind: packageId:
    let
      args = {
        inherit packageId;
        features = rootFeatures;
        runTests = true;
      };
    in
    if featureUnification != "package" && usesWorkspaceMergedFeatures args then
      workspaceTargetsGraphs.${kind}
    else
      targetsGraphWith kind (rootMergedFeatures args);

  # The graph of `memberTargetsGraph` with the resolved features
  # `mergedFeatures`.
  targetsGraphWith =
    kind: mergedFeatures:
    builtRustCratesGraph {
      inherit mergedFeatures;
      crateConfigs = crates;
      buildRustCrateForPkgsFunc = buildRustCrateForPkgsWithOverrides defaultCrateOverrides;
      makeTarget = makeDefaultTarget;
      withDevDependencies = _: false;
      profile = targetsCargoProfile kind;
    };

  # The graphs of `memberTargetsGraph` for all workspace members, with
  # featureUnification = "workspace" or "metadata".
  workspaceTargetsGraphs = lib.genAttrs [
    "example"
    "bench"
  ] (kind: targetsGraphWith kind workspaceMergedFeatures.test);

  /*
    The derivation that builds the examples (`kind = "example"`, the
    member's `examplesBuild`) or the benchmarks (`"bench"`, `benchesBuild`)
    of the workspace member `packageId` with crate2nix's buildRustCrate
    (`buildTargets`), into `examples/` or `benches/`: the member with its
    dev-dependencies in `memberTargetsGraph`, with the settings of
    `example.build` or `bench.build`.
  */
  memberTargetsBuild =
    kind: packageId:
    let
      graph = rootGraphOf crates packageId (memberTargetsGraph kind packageId);
      attribute = if kind == "example" then "examplesBuild" else "benchesBuild";
    in
    unlessUnsupported (
      requireBuildRustCrateFeature
        "`${attribute}` (and the `${if kind == "example" then "examples" else "benches"}` check)"
        "examplesBenches"
        (buildCrateInGraph {
          inherit graph packageId;
          withDevDependencies = true;
          targets = {
            inherit kind;
            inherit (memberTargetsOf kind packageId) selected;
          };
        })
    );

  /*
    `drv`, a derivation or an error that a buildRustCrate doesn't support
    it: then not a derivation, but a value whose use (its `drvPath`,
    `outPath` or as a string) is that error, so that e.g. `nix-build -A
    workspaceMembers.<member>` and `lib.isDerivation` on the attributes of
    a member still work with nixpkgs' buildRustCrate.
  */
  unlessUnsupported =
    drv:
    if (builtins.tryEval (builtins.seq (drv.type or null) true)).success then
      drv
    else
      {
        type = "crate2nix-unsupported";
        drvPath = drv.drvPath;
        outPath = drv.outPath;
        __toString = _: drv.outPath;
      };

  # The member's `examplesBuild`, see `memberTargetsBuild`.
  memberExamplesBuild = memberTargetsBuild "example";

  # The member's `benchesBuild`, see `memberTargetsBuild`.
  memberBenchesBuild = memberTargetsBuild "bench";

  /*
    The `benches` check of the workspace member `packageId`: runs each
    benchmark of `benchesBuild` once, without arguments but the `flags` of
    crate2nixConfig's `bench.run`, like `cargo test --bench '*'`, so that
    libtest and criterion run each benchmark once in test mode, without
    measuring. With the test runner (`testRun`): in the `checkPhase` of a
    derivation of its own, in a writable copy of the source, with the
    `env`, `flags`, `inputs`, `preRun` and `postRun` of `bench.run."*"` and
    `bench.run.<name>`. Its output is the log.
  */
  memberBenchesCheck =
    packageId:
    let
      benches = memberBenchesBuild packageId;
      run = (memberTargetsOf "bench" packageId).settings.run;
      withEnable = settings: settings // { enable = null; };
      # The benchmarks as the test executables of a test build, as `testRun`
      # takes them: all of the kind "test", named after their targets.
      testBuild =
        (rootPkgsOf packageId).runCommand "${benches.name}-run"
          {
            nativeBuildInputs = [ pkgs.buildPackages.jq ];
          }
          ''
            mkdir -p $out/tests $out/bin
            for f in ${benches}/benches/*; do
              [ -f "$f" ] || continue
              name=$(basename "$f")
              ln -s "$f" "$out/tests/$name"
              jq -n --arg name "$name" '{ ($name): { name: $name, kind: "test" } }'
            done | jq -s 'add // { }' > $out/tests.json
          '';
    in
    testRun {
      crate = benches;
      testCrate = benches;
      crateConfig = crates.${packageId} or { };
      testKinds = [ "test" ];
      inherit testBuild;
      name = "${benches.name}-check";
      inCheckPhase = true;
      run = {
        "*" = withEnable run."*";
        integration = lib.mapAttrs (_: withEnable) (removeAttrs run [ "*" ]);
        lib = { };
        bins = { };
        doc = { };
      };
      testPkgs = rootPkgsOf packageId;
    };

  /*
    The testing attributes of the workspace member `packageId`, sharing one
    test build (that of `testBuildOnly`, with the `doctest` output if the
    `doctests` check is enabled):

    * `checks`: see `memberChecks`.
    * `runTests { kinds ? [ "lib" "bins" "integration" ], targets ? null,
      inputs ? [ ], env ? { }, flags ? [ ], preRun ? "", postRun ? "",
      engine ? null, name ? "<crate>-run-tests" }`: a derivation that runs the selected
      tests of the test build with the default runner: those of the kinds
      `kinds` (`lib`, `bins`, `integration`, `doc`), only the targets
      `targets` if given (whether `test.run` enables them or not), with
      the `test.run` settings and then these.
  */
  memberTesting =
    packageId:
    memberTestingIn {
      inherit packageId;
      graphWith =
        runTests:
        builtRustCratesWithFeatures {
          inherit packageId runTests;
          features = rootFeatures;
        };
    };

  /*
    `memberTesting packageId`, with the crate graphs `graphWith runTests`:
    the graph of `build` (`runTests = false`) or of the tests, as
    `builtRustCratesWithFeatures` returns it for the member with
    `rootFeatures`, or the same graph with shared derivations (see
    `sharedRootGraphs`).
  */
  memberTestingIn =
    { packageId, graphWith }:
    let
      enabled = if usesCrate2nixConfig then crate2nixConfigResolved.checksFor packageId else { };
      canRun = canRunTestsOf packageId;
      testPkgs = rootPkgsOf packageId;
      builtWith = runTests: (graphWith runTests).crates.${packageId};
      crate = builtWith false;
      crateConfig = crates.${packageId} or { };
      doc = enabled.doctests.enable or false;
      testCrate = builtWith true;
      # Only `doc` needs crate2nix's buildRustCrate: with another one,
      # `tests` keeps working.
      docTestCrate = requireBuildRustCrateFeature "the `doctests` check" "doctests" testCrate;
      supportsDoctests =
        (testCrate.crate2nix.builder or null) == "crate2nix"
        && builtins.elem "doctests" (testCrate.crate2nix.features or [ ]);
      testBuildWith =
        testCrate: doctests:
        crateTestBuild {
          inherit testCrate crateConfig;
          doctests = doctests && (crateConfig.libDoctest or true);
          manifestDirInStore = testManifestDirInStore packageId;
        };
      # One test build for both `tests` and `doc`, with doctests, so that
      # the test executables compile once.
      testBuilds = {
        tests = testBuildWith testCrate (doc && supportsDoctests);
        doctests = testBuildWith docTestCrate true;
      };
      check =
        name: testKinds:
        testRun (
          testEngine
          // {
            inherit
              crate
              testCrate
              crateConfig
              testKinds
              testPkgs
              ;
            testBuild = testBuilds.${name};
            name = "${crate.name}-${name}";
            inCheckPhase = true;
            run = configRun;
            inherit namedTargets withRunner;
          }
        );
      configRun =
        if usesCrate2nixConfig then crate2nixConfigResolved.testRunFor packageId else emptyTestRun;
      # `{ engine; nextest; }` of `testRun`. The crate2nixConfig library of an
      # older crate2nix doesn't have it.
      testEngine =
        if usesCrate2nixConfig then (crate2nixConfigResolved.testEngineFor or (_: { })) packageId else { };
      namedTargets =
        if usesCrate2nixConfig then crate2nixConfigResolved.testTargetsFor packageId else { };
      knownTargets = recordedTestTargets crateConfig;
      # crate2nixConfig's `checks.testTargets`: one `tests` check per test
      # target, by the kinds of `test.run` and the names of tests.json.
      testTargetChecksWith =
        all:
        let
          features = testCrate.crateFeatures or [ ];
          # As buildRustCrate: binaries whose required features aren't
          # enabled are not built.
          built = t: lib.all (f: lib.elem f features) (t.requiredFeatures or [ ]);
          hasLib =
            crateConfig.hasLib
              or (throw "crate2nix: the `testTargets` check of ${crate.crateName} needs a Cargo.nix generated by crate2nix 0.16.0 or later; regenerate it");
          targets = {
            lib = lib.optional hasLib (
              lib.replaceStrings [ "-" ] [ "_" ] (crateConfig.libName or crateConfig.crateName)
            );
            bins = map (b: b.name or crateConfig.crateName) (
              builtins.filter (b: !(b ? name && b.name == ",") && built b) (crateConfig.crateBin or [ ])
            );
            # buildRustCrate builds all files in tests/, whatever their
            # `test` and `required-features`.
            integration = crateConfig.integrationTestNames or [ ];
          };
          checkFor =
            kind: target:
            let
              name = "${crate.name}-test-${kind}-${target}";
              runWith =
                args:
                testRun (
                  testEngine
                  // {
                    inherit
                      crate
                      testCrate
                      crateConfig
                      testPkgs
                      name
                      ;
                    testKinds = [ testRunKinds.${kind} ];
                    testBuild = testBuilds.tests;
                    run = configRun;
                    only = [ target ];
                    # Only the `inputs` and `env` of this target and of
                    # `"*"`, not of the other targets of the kind.
                    withRunner.${kind} = builtins.filter (n: n != "*" && n != target) (
                      builtins.attrNames (configRun.${kind} or { })
                    );
                  }
                  // args
                );
              defaultRunner = runWith { inCheckPhase = true; };
              runner = targetRunner kind target;
            in
            if runner == null then
              defaultRunner
            else
              runner {
                inherit name kind defaultRunner;
                runScript = runWith { asScript = true; };
                testName = target;
                src = testCrate.src or crate.src;
                build = crate;
                testBinaries = testBuilds.tests;
                pkgs = testPkgs;
              };
          # A runner for a target that the test build doesn't have would
          # never run.
          missing = lib.concatLists (
            lib.mapAttrsToList (
              kind: names:
              map (n: "test.run.${kind}.${n}.runner") (builtins.filter (n: !(lib.elem n targets.${kind})) names)
            ) withRunner
          );
        in
        if missing != [ ] then
          throw "crate2nix: ${lib.concatStringsSep ", " missing} of ${crate.crateName} in crate2nixConfig: the test build has no such target (it has: ${
            lib.concatStringsSep ", " (
              lib.concatLists (lib.mapAttrsToList (kind: map (n: "${kind}.${n}")) targets)
            )
          }), e.g. because of a typo, or a binary whose required-features aren't enabled"
        else
          lib.mapAttrs (
            kind: names:
            lib.genAttrs (builtins.filter (
              target: testRunEnabled configRun kind target && (all || targetRunner kind target != null)
            ) names) (checkFor kind)
          ) targets;
      # crate2nixConfig's `checks.testGroups`: `testGroups`, one derivation per
      # group of tests, or partition of one, and `testGroupsDisjoint`, which
      # fails if a test is in several of them.
      testGroupChecks =
        let
          groups =
            if testEngine.engine or "libtest" != "nextest" then
              throw "crate2nix: the `testGroups` check of ${crate.crateName} needs cargo-nextest: set `test.engine = \"nextest\"` in crate2nixConfig"
            else
              crate2nixConfigResolved.testGroupsFor packageId;
          filtersets = lib.mapAttrs' (_: settings: lib.nameValuePair settings.group settings.filterset) (
            lib.filterAttrs (_: settings: !settings.isRest) groups
          );
          runWith =
            args:
            testRun (
              testEngine
              // {
                inherit
                  crate
                  testCrate
                  crateConfig
                  testPkgs
                  namedTargets
                  withRunner
                  ;
                testKinds = selectedTestKinds true;
                testBuild = testBuilds.tests;
                inCheckPhase = true;
                run = configRun;
              }
              // args
            );
        in
        {
          testGroups = lib.mapAttrs (
            group: settings:
            runWith {
              name = "${crate.name}-test-group-${group}";
              group = settings;
              noTests = if settings.mayBeEmpty then "pass" else "fail";
              extraRun = {
                enable = null;
                inherit (settings) inputs env;
                flags = [ ];
                preRun = "";
                postRun = "";
              };
            }
          ) groups;
        }
        # `rest` can't overlap with a group, nor the partitions of a group with
        # each other.
        // lib.optionalAttrs (lib.length (builtins.attrNames filtersets) > 1) {
          testGroupsDisjoint = runWith {
            name = "${crate.name}-test-groups-disjoint";
            compareGroups = filtersets;
          };
        };
      # crate2nixConfig's `test.run.<kind>.<target>.runner` of a target, or
      # null.
      targetRunner = kind: target: (configRun.${kind}.${target} or { }).runner or null;
      # The targets with a runner of their own, which the `tests` check
      # leaves to it, by the kinds of `test.run`.
      withRunner = lib.genAttrs [ "lib" "bins" "integration" ] (
        kind:
        builtins.filter (
          target: target != "*" && targetRunner kind target != null && testRunEnabled configRun kind target
        ) (builtins.attrNames (configRun.${kind} or { }))
      );
      hasRunners = lib.any (names: names != [ ]) (builtins.attrValues withRunner);
      runTests =
        {
          kinds ? [
            "lib"
            "bins"
            "integration"
          ],
          targets ? null,
          inputs ? [ ],
          env ? { },
          flags ? [ ],
          preRun ? "",
          postRun ? "",
          engine ? null,
          name ? "${crate.name}-run-tests",
        }:
        let
          kindOf =
            kind:
            testRunKinds.${kind}
              or (throw "crate2nix: runTests: unknown kind `${toString kind}`, expected one of ${lib.concatStringsSep ", " (builtins.attrNames testRunKinds)}");
          known = lib.concatMap (kind: knownTargets.${kind} or [ ]) kinds;
          unknown = builtins.filter (t: !(lib.elem t known)) (if targets == null then [ ] else targets);
          testKinds = map kindOf kinds;
        in
        if !canRun then
          throw "crate2nix: runTests: ${crate.crateName} is built for ${stdenv.hostPlatform.config}, whose test executables can't run on ${stdenv.buildPlatform.config}"
        else if targets == [ ] then
          throw "crate2nix: runTests: `targets` is empty; leave it out to run all tests of the kinds"
        else if unknown != [ ] then
          throw "crate2nix: runTests: ${crate.crateName} has no targets ${lib.concatStringsSep ", " unknown} of the kinds ${lib.concatStringsSep ", " kinds}; it has: ${lib.concatStringsSep ", " known}"
        else
          testRun (
            testEngine
            // {
              inherit
                crate
                testCrate
                crateConfig
                testKinds
                name
                namedTargets
                testPkgs
                ;
              testBuild = if lib.elem "doc" testKinds then testBuilds.doctests else testBuilds.tests;
              inCheckPhase = true;
              run = configRun;
              only = targets;
              # Selected targets without tests ran nothing.
              noTests = if targets == null then "pass" else "fail";
              extraRun = {
                enable = null;
                inherit
                  engine
                  inputs
                  env
                  flags
                  preRun
                  postRun
                  ;
              };
            }
          );
      # The member compiled once more with clippy-driver, in the graph of
      # `build` (`runTests = false`): the dependencies are those of `build`;
      # or in the graph of the tests (`runTests = true`): with the member's
      # dev-dependencies, as `testCrate`. Like `cargo clippy`, the member's
      # targets without code generation (`checkOnly`), if the builder
      # supports it; the dependencies are built as usual.
      clippyIn =
        runTests:
        let
          graph = graphWith runTests;
          # The same profile as `build` (or as the tests): an opt-level of
          # its own would change `cfg(debug_assertions)`.
          buildRustCrate =
            args:
            let
              d = graph.context.buildRustCrate (
                args
                // {
                  useClippy = true;
                  # Lints fire and `deny` fails: no cap, whatever the
                  # crate's `capLints` (e.g. "warn" of the base config
                  # "0.16").
                  capLints = "forbid";
                  # As flags, before the `args`.
                  lints = { };
                }
              );
              # After all other flags, also crate2nixConfig's
              # `extraRustcOpts` (arguments of buildRustCrate, too), so that
              # the `args` override them. buildRustCrate would put the
              # `lints` after `extraRustcOpts`.
              flags = lintsToRustcFlags (args.lints or { }) ++ enabled.clippy.args;
            in
            # Without `override`, not crate2nix's buildRustCrate: the check
            # fails with `requireBuildRustCrateFeature`.
            if d ? override then
              d.override (
                a:
                {
                  extraRustcOpts = (a.extraRustcOpts or [ ]) ++ flags;
                }
                // lib.optionalAttrs (buildRustCrateSupports "checkOnly" d) {
                  checkOnly = true;
                }
              )
            else
              d;
          drv = buildCrateInGraph {
            graph = graph // {
              context = graph.context // {
                inherit buildRustCrate;
              };
            };
            inherit packageId;
            withDevDependencies = runTests;
          };
        in
        drv;
      # The name of a clippy check, and with `checkOnly`, no hooks after
      # compilation: there are no libraries or executables (only their
      # metadata, and empty placeholders for the executables in target/bin)
      # and no `lib` output, so hooks that use them, e.g. a `postInstall`
      # with `wrapProgram $out/bin/<name>`, would fail the check. They run
      # after compilation and can't change what clippy reports. The hooks
      # before compilation stay (they can, e.g. with environment variables
      # or generated sources).
      asClippyCheck =
        drv:
        drv.overrideAttrs (
          old:
          {
            name = "${old.name}-clippy";
          }
          // lib.optionalAttrs (buildRustCrateSupports "checkOnly" drv) {
            postBuild = "";
            preInstall = "";
            postInstall = "";
            preFixup = "";
            postFixup = "";
          }
        );
      clippy = asClippyCheck (
        requireBuildRustCrateFeature "the `clippy` check" "clippy" (clippyIn false)
      );
      # Like `cargo clippy --tests`: the library and the binaries compiled
      # as tests and the integration tests, as the test build of `tests`
      # compiles them, with clippy-driver. `clippy` covers the library and
      # the binaries themselves. With `checkOnly`, only their metadata, so
      # not with `crateTestBuild`, which records the test executables;
      # without it, as `crateTestBuild` builds them.
      clippyTests =
        let
          testCrate = requireBuildRustCrateFeature "the `clippyTests` check" "clippy" (clippyIn true);
        in
        asClippyCheck (
          if buildRustCrateSupports "checkOnly" testCrate then
            testCrate.override (
              _:
              {
                buildTests = true;
              }
              // testsWithoutHarnessArgs { inherit testCrate crateConfig; }
            )
          else
            crateTestBuild {
              inherit testCrate crateConfig;
            }
        );
      clippyEnabled = enabled.clippy.enable or false;
      # `doc`, `docWithDependencies` and the `docs` check.
      docs = memberDocsIn {
        inherit packageId;
        buildGraph = graphWith false;
        checkArgs = enabled.docs.args or [ "-Dwarnings" ];
      };
      # See `memberTestRunner`.
      testRunner =
        let
          name = "${crate.crateName}-test-runner";
          # null for a crate outside of the directory of Cargo.nix.
          relativePath = crateConfig.localCrate.relativePath or null;
          # Why there is no runner, or null. Not an evaluation error, so that
          # e.g. `nix-build -A rootCrate` still works, but a program that
          # fails with it.
          problem =
            if relativePath == null then
              "${crate.crateName} is not in the directory of Cargo.nix (`localCratesSrc`), so the runner can't find it in the checkout"
            else if !canRun then
              "${crate.crateName} is built for ${stdenv.hostPlatform.config}, whose test executables can't run on ${stdenv.buildPlatform.config}"
            else
              null;
          drv = testBuilds.tests;
          # As in `testRun`.
          binaries = if buildRustCrateSupports "testKinds" testCrate then drv else crate;
          kinds = [
            "lib"
            "bins"
            "integration"
          ];
          inputs =
            configRun."*".inputs
            ++ lib.concatMap (
              kind: lib.concatMap (s: s.inputs or [ ]) (builtins.attrValues (configRun.${kind} or { }))
            ) kinds;
          env = lib.mapAttrs (_: testRunEnvValue) configRun."*".env;
        in
        if problem != null then
          # On the build platform, also when cross-compiling.
          testPkgs.buildPackages.writeShellScriptBin name ''
            echo ${lib.escapeShellArg "${name}: ${problem}"} >&2
            exit 1
          ''
        else
          testPkgs.writeShellApplication {
            inherit name;
            runtimeInputs = [
              testPkgs.jq
              testPkgs.coreutils
              testPkgs.gawk
            ]
            ++ inputs;
            text = ''
              # The crate's directory in the checkout: the directory of
              # Cargo.nix (with Cargo.lock) is CRATE2NIX_WORKSPACE_ROOT or
              # the first one from $PWD upwards with the crate at its path,
              # i.e. with its name in `[package]` (not e.g. a nested
              # workspace for fuzzing).
              relativePath=${lib.escapeShellArg relativePath}
              packageName=${lib.escapeShellArg crate.crateName}
              nameIn() {
                awk -F '"' '
                  /^[[:space:]]*\[/ { p = ($0 ~ /^[[:space:]]*\[package\][[:space:]]*(#.*)?$/) }
                  p && /^[[:space:]]*name[[:space:]]*=/ { print $2; exit }
                ' "$1"
              }
              root=''${CRATE2NIX_WORKSPACE_ROOT:-}
              if [ -z "$root" ]; then
                dir=$PWD
                while :; do
                  if [ -e "$dir/Cargo.lock" ] && [ -e "$dir$relativePath/Cargo.toml" ] \
                    && [ "$(nameIn "$dir$relativePath/Cargo.toml")" = "$packageName" ]; then
                    root=$dir
                    break
                  fi
                  [ "$dir" != / ] || break
                  dir=$(dirname "$dir")
                done
              fi
              if [ -z "$root" ] || [ ! -e "$root$relativePath/Cargo.toml" ]; then
                echo "${name}: can't find the crate $packageName at .$relativePath" >&2
                echo "  in a directory with Cargo.lock from $PWD upwards;" >&2
                echo "  run it in the checkout or set CRATE2NIX_WORKSPACE_ROOT." >&2
                exit 1
              fi
              crateDir=$(cd "$root$relativePath" && pwd)

              # Like cargo test, which runs the tests in the crate's
              # directory. The paths of the sources (`file!()`) are relative
              # to it, so it is insta's workspace root, too.
              export CARGO_MANIFEST_DIR=$crateDir
              export INSTA_WORKSPACE_ROOT=''${INSTA_WORKSPACE_ROOT:-$crateDir}
              export RUST_BACKTRACE=''${RUST_BACKTRACE:-1}
              # crate2nixConfig's `test.run."*".env`, unless set.
              ${lib.concatStrings (
                lib.mapAttrsToList (n: v: ''
                  if [ -z "''${${n}+set}" ]; then export ${n}=${lib.escapeShellArg v}; fi
                '') env
              )}
              # Copies of the executables, so that `std::env::current_exe()`
              # doesn't point into the store, next to the crate's binaries,
              # outside of the checkout.
              work=$(mktemp -d)
              trap 'rm -rf "$work"' EXIT
              for i in ${binaries}/bin/*; do
                [ -e "$i" ] || continue
                cp -r "$i" "$work"
              done

              cd "$crateDir"
              status=0
              # In cargo's order: the library, the binaries, the
              # integration tests.
              for file in $(jq -r '
                {"lib": 0, "bin": 1, "test": 2} as $order
                | to_entries
                | map(select($order[.value.kind] != null))
                | sort_by($order[.value.kind], .value.name // .key)
                | .[].key' ${drv}/tests.json); do
                cp ${drv}/tests/"$file" "$work/$file"
                chmod +w "$work/$file"
                echo "${name}: $file" >&2
                # All of them, also after a failure, e.g. to write all
                # snapshots.
                "$work/$file" "$@" || status=$?
              done
              exit "$status"
            '';
          };
    in
    {
      checks =
        lib.optionalAttrs canRun (
          lib.optionalAttrs (enabled.tests.enable or false) {
            tests = check "tests" (selectedTestKinds true);
          }
          // lib.optionalAttrs doc { doctests = check "doctests" [ "doc" ]; }
          // lib.optionalAttrs (enabled.testGroups.enable or false) testGroupChecks
          # With `testTargets`, all targets; otherwise, with `tests` or
          # `testGroups`, those with a runner of their own.
          // lib.optionalAttrs (enabled.testTargets.enable or false) {
            testTargets = testTargetChecksWith true;
          }
          //
            lib.optionalAttrs
              (
                !(enabled.testTargets.enable or false)
                && (enabled.tests.enable or false || enabled.testGroups.enable or false)
                && hasRunners
              )
              {
                testTargets = testTargetChecksWith false;
              }
        )
        // lib.optionalAttrs clippyEnabled { inherit clippy; }
        # No executables run: also when cross-compiling.
        // lib.optionalAttrs (enabled.docs.enable or false) { docs = docs.check; }
        // lib.optionalAttrs (enabled.fmt.enable or false) {
          fmt = fmtCheck {
            inherit crate crateConfig;
            rustfmt = crate2nixConfigResolved.rustfmtFor testPkgs;
          };
        }
        # `tests` is absent in the settings of the crate2nixConfig library of
        # an older crate2nix.
        // lib.optionalAttrs (clippyEnabled && (enabled.clippy.tests or false)) {
          inherit clippyTests;
        }
        // lib.optionalAttrs (enabled.examples.enable or false) {
          examples = memberExamplesBuild packageId;
        }
        // lib.optionalAttrs (canRun && (enabled.benches.enable or false)) {
          benches = memberBenchesCheck packageId;
        };
      inherit runTests testRunner docs;
    };

  /*
    The `doc` settings of crate2nixConfig for the crate `packageId`
    (`{ rustdocFlags; includeInDependents; features; }`), with the defaults
    without a crate2nixConfig (or with the library of an older crate2nix).
  */
  docSettingsFor =
    packageId:
    let
      defaults = {
        rustdocFlags = [ ];
        includeInDependents = true;
        features = "build";
      };
    in
    if usesCrate2nixConfig then
      defaults // (crate2nixConfigResolved.docFor or (_: { })) packageId
    else
      defaults;

  /*
    The features that the workspace member `packageId` is documented with,
    for its `doc.features` (see config.nix): `null` for those of `build`,
    otherwise the list of features, as `rootFeatures`.
  */
  docFeaturesOf =
    packageId:
    let
      features = (docSettingsFor packageId).features;
      crateConfig = crates.${packageId};
      list = if features == "all" then builtins.attrNames (crateConfig.features or { }) else features;
    in
    if features == "build" then
      null
    else if featureUnification == "metadata" then
      throw "crate2nix: `doc.features` of ${crateConfig.crateName} in crate2nixConfig: with featureUnification = \"metadata\", every crate has the features that `crate2nix generate` resolved, so the docs can only use those of `build` (`\"build\"`). Use featureUnification = \"workspace\" or \"package\" for other features."
    else if sortedUnique list == sortedUnique rootFeatures then
      null
    else
      list;

  /*
    The crate graph that the workspace member `packageId` is documented in:
    with its `doc.features`, resolved once more as for the tests (see
    `builtRustCratesWithFeatures`), or `buildGraph`, the graph of `build`,
    for the features of `build`.
  */
  docGraphOf =
    { packageId, buildGraph }:
    let
      features = docFeaturesOf packageId;
    in
    if features == null then
      buildGraph
    else
      builtRustCratesWithFeatures {
        inherit packageId features;
        runTests = false;
      };

  /*
    The crates that the docs of the root crate `packageId`, built in
    `graph` (as `builtRustCratesWithFeatures` returns it), document: the
    root itself and, with `withDependencies`, its transitive normal
    dependencies (no build or dev dependencies, but proc-macros and their
    dependencies), in dependency order, so that the links between them
    resolve. As `[ { packageId; drv; graph; isRoot; } ]`, `drv` the crate's
    derivation in its graph.

    Like cargo: dependencies whose library has `doc = false` are left out,
    and so are those with `doc.includeInDependents = false`; of several
    crates with the same library name, the root, otherwise the newest
    version is documented (cargo's `remove_duplicate_doc`). A crate built
    both for the target and for the build platform is documented as built
    for the target.
  */
  docCrates =
    {
      graph,
      packageId,
      withDependencies,
    }:
    docCratesOfRoots {
      roots = [ { inherit graph packageId; } ];
      inherit withDependencies;
    };

  /*
    `docCrates` for several roots (`[ { graph; packageId; } ]`, each crate
    in the graph it is built in), as `cargo doc --workspace` documents
    several members in one tree: the roots, and with `withDependencies`
    their transitive normal dependencies, in dependency order (the
    dependencies of the first root first). Every root is documented, with
    its binaries (`isRoot`), whatever its `doc.includeInDependents`; of the
    crates with the same library name, a root wins over the dependencies
    (of several roots, the newest version, otherwise the first).
  */
  docCratesOfRoots =
    {
      roots,
      withDependencies,
    }:
    let
      # `dropDependencies`: as in `build`, without the dependencies.
      dropsDependencies = node: (docBuildSettingsOf node).dropDependencies or false;
      nodeOf = graph: packageId: {
        key = "${if graph.forHost then "host" else "target"} ${packageId}";
        inherit graph packageId;
      };
      depsOf =
        node:
        let
          enabled = enabledCrateDependencies {
            crateConfigs = crates;
            inherit (node) packageId graph;
            features = node.graph.features.${node.packageId} or [ ];
            withDevDependencies = false;
          };
        in
        map (
          dependency:
          nodeOf (
            if isProcMacroDependency crates dependency then node.graph.build else node.graph
          ) dependency.packageId
        ) (lib.optionals (!dropsDependencies node) enabled.dependencies);
      # Depth-first, each crate after its dependencies.
      visit =
        acc: node:
        if acc.seen ? ${node.key} then
          acc
        else
          let
            after = lib.foldl' visit (
              acc
              // {
                seen = acc.seen // {
                  ${node.key} = true;
                };
              }
            ) (lib.optionals withDependencies (depsOf node));
          in
          after // { order = after.order ++ [ node ]; };
      rootNodes = map (root: nodeOf root.graph root.packageId) roots;
      rootKeys = lib.genAttrs (map (node: node.key) rootNodes) (_: true);
      ordered =
        (lib.foldl' visit {
          seen = { };
          order = [ ];
        } rootNodes).order;
      isRoot = node: rootKeys ? ${node.key};
      libNameOf = id: lib.replaceStrings [ "-" ] [ "_" ] (crates.${id}.libName or crates.${id}.crateName);
      # A root whose library has `doc = false` is documented with its
      # binaries only, so its library name takes no part in the dedup.
      dedupKeyOf =
        node:
        if isRoot node && !(crates.${node.packageId}.libDoc or true) then
          "bins-only ${node.key}"
        else
          libNameOf node.packageId;
      documented =
        node:
        isRoot node
        || (crates.${node.packageId}.libDoc or true) && (docSettingsFor node.packageId).includeInDependents;
      # Built for the target, if it is in both graphs.
      inTargetGraph = builtins.listToAttrs (
        map (node: lib.nameValuePair node.packageId true) (
          builtins.filter (node: !node.graph.forHost) ordered
        )
      );
      candidates = builtins.filter (
        node: documented node && (!node.graph.forHost || !(inTargetGraph ? ${node.packageId}))
      ) ordered;
      # The crate documented for each library name.
      chosen = lib.mapAttrs (
        _: nodes:
        let
          rootsOf = builtins.filter isRoot nodes;
          newer =
            a: b: builtins.compareVersions crates.${a.packageId}.version crates.${b.packageId}.version > 0;
        in
        (builtins.head (lib.sort newer (if rootsOf != [ ] then rootsOf else nodes))).key
      ) (lib.groupBy dedupKeyOf candidates);
    in
    map (node: {
      inherit (node) packageId graph;
      drv = node.graph.crates.${node.packageId};
      isRoot = isRoot node;
    }) (builtins.filter (node: chosen.${dedupKeyOf node} == node.key) candidates);

  /*
    The crate2nixConfig settings of the build of a crate that the docs
    document, `{ graph; packageId; }` (a graph of the docs, see
    `docCrates`).
  */
  docBuildSettingsOf =
    { graph, packageId, ... }:
    if usesCrate2nixConfig then
      crate2nixConfigResolved.settingsFor {
        inherit packageId;
        variant = if graph.forHost then "buildPlatform" else "normal";
        usesBuildPackages = graph.forHost && isCrossCompiling;
      }
    else
      { };

  /*
    The derivation of crate2nix's buildRustCrate (`rustdocOf`) that has
    what is needed to document the crate `drv`, a crate derivation, with
    rustdoc: `bin/run-rustdoc`. `extraLints` (a `[lints]` table, e.g. `{
    rustdoc = { ... }; }`) are added to its `lints`, as rustdoc gets them
    (and as buildRustCrate does, its lints are then no longer capped by
    default). Without hooks after the build of `drv` (e.g. a `postInstall`
    with `wrapProgram $out/bin/<name>`), as nothing is compiled.
  */
  rustdocDerivation =
    {
      drv,
      extraLints ? { },
    }:
    (
      (requireBuildRustCrateFeature "documenting crates (`doc`, `docWithDependencies`, the `docs` check)"
        "rustdoc"
        drv
      ).override
        (
          args:
          {
            rustdocOf = drv;
          }
          // lib.optionalAttrs (extraLints != { }) {
            lints = (args.lints or { }) // extraLints;
          }
        )
    ).overrideAttrs
      (_: {
        postBuild = "";
        preInstall = "";
        postInstall = "";
        preFixup = "";
        postFixup = "";
      });

  /*
    A derivation with the docs of the crates `entries` (see `docCrates`) in
    `share/doc`, generated with rustdoc in that order into one directory,
    like `cargo doc` into target/doc, and an `index.html` that redirects to
    those of the root. The root is documented with its library and binaries
    and `rootArgs` (e.g. the `args` of the `docs` check), the other crates
    only with their library and with their lints capped (`--cap-lints
    allow`), as cargo does for the dependencies. `rootCapLints` replaces
    the root's `capLints` if not null.

    Each crate gets the `rustdocflags` of .cargo/config.toml (if it is built
    for the host platform, as cargo applies them with `--target`) and then
    its `doc.rustdocFlags`, and its `env` of crate2nixConfig and the `[env]`
    of .cargo/config.toml, like its build. The root also gets the lints of
    the `rustdoc` table of its Cargo.toml with `lints = "cargo"`, which
    `build` doesn't have.
  */
  docTree =
    {
      name,
      entries,
      rootArgs ? [ ],
      rootCapLints ? null,
      # The script that writes `share/doc/index.html`, by default a
      # redirect to the docs of the (first) root, see `docIndexScript`.
      indexScript ? docIndexScript {
        redirectTo =
          docLibNameOf
            (lib.findFirst (e: e.isRoot) (throw "crate2nix: docTree without root") entries).packageId;
      },
    }:
    let
      settingsOf = docBuildSettingsOf;
      # The `rustdoc` lints of Cargo.toml, with `lints = "cargo"`, which
      # `build` doesn't get.
      cargoRustdocLints =
        entry:
        lib.optionalAttrs
          ((settingsOf entry).lints or null == "cargo" && crates.${entry.packageId} ? cargoLints.rustdoc)
          {
            inherit (crates.${entry.packageId}.cargoLints) rustdoc;
          };
      forHostPlatform = entry: entry.graph.pkgs.stdenv.hostPlatform.config == stdenv.hostPlatform.config;
      dotCargoConfigEnv = dotCargoConfigResolved.env.vars;
      envScript = pkgs.buildPackages.writeText "crate2nix-cargo-config-env.sh" (
        dotCargoConfigLib.envHookScript dotCargoConfigEnv
      );
      rustdocOf =
        entry:
        rustdocDerivation {
          inherit (entry) drv;
          extraLints = lib.optionalAttrs entry.isRoot (cargoRustdocLints entry);
        };
      commandOf =
        entry:
        let
          rustdoc = rustdocOf entry;
          # Otherwise the crate's `capLints`.
          capLints = if !entry.isRoot then "allow" else rootCapLints;
          flags =
            lib.optionals (forHostPlatform entry) dotCargoConfigRustdocflags
            ++ (docSettingsFor entry.packageId).rustdocFlags
            ++ lib.optionals entry.isRoot rootArgs;
          env = lib.mapAttrs (_: testRunEnvValue) ((settingsOf entry).env or { });
          libDoc = crates.${entry.packageId}.libDoc or true;
          targets = if !entry.isRoot then [ "--lib" ] else lib.optional libDoc "--lib" ++ [ "--bins" ];
        in
        ''
          (
            ${lib.concatStrings (lib.mapAttrsToList (n: v: "export ${n}=${lib.escapeShellArg v}\n  ") env)}${
              lib.optionalString (dotCargoConfigEnv != { }) "source ${envScript}; crate2nixSetCargoConfigEnv\n  "
            }exec ${rustdoc}/bin/run-rustdoc --out-dir "$out/share/doc" ${lib.escapeShellArgs targets}${
              lib.optionalString (capLints != null) " --cap-lints ${capLints}"
            } -- ${lib.escapeShellArgs flags}
          )
        '';
    in
    pkgs.buildPackages.runCommand name
      {
        passthru = {
          # The crates documented, by package id.
          documentedCrates = map (e: e.packageId) entries;
          # Their derivations with `run-rustdoc`, in that order.
          rustdocDerivations = map rustdocOf entries;
        };
      }
      ''
        mkdir -p $out/share/doc
        ${lib.concatMapStrings commandOf entries}
        ${indexScript}
      '';

  # The name of the directory of the docs of the library of `packageId`, its
  # library name.
  docLibNameOf =
    packageId:
    lib.replaceStrings [ "-" ] [ "_" ] (crates.${packageId}.libName or crates.${packageId}.crateName);

  /*
    A script that writes the `index.html` of the docs in
    `$out/share/doc`: like docs.rs, a redirect to the docs of the crate
    `redirectTo` (a directory name, e.g. a library name), if they exist,
    otherwise a list of the links to those of `links` (directory names)
    that exist, if any.
  */
  docIndexScript =
    {
      redirectTo ? null,
      links ? [ ],
    }:
    let
      doc = "$out/share/doc";
      redirect = ''
        cat > ${doc}/index.html <<'EOF'
        <!DOCTYPE html>
        <meta http-equiv="refresh" content="0; url=${redirectTo}/index.html">
        <a href="${redirectTo}/index.html">${redirectTo}</a>
        EOF
      '';
      list = ''
        items=
        for dir in ${lib.escapeShellArgs links}; do
          if [ -e "${doc}/$dir/index.html" ]; then
            items="$items<li><a href=\"$dir/index.html\">$dir</a></li>
        "
          fi
        done
        if [ -n "$items" ]; then
          {
            echo '<!DOCTYPE html>'
            echo '<meta charset="utf-8"><title>Crates</title>'
            echo '<h1>Crates</h1>'
            echo '<ul>'
            printf '%s' "$items"
            echo '</ul>'
          } > ${doc}/index.html
        fi
      '';
    in
    if redirectTo == null then
      list
    else if links == [ ] then
      ''
        if [ -e ${doc}/${redirectTo}/index.html ]; then
        ${redirect}fi
      ''
    else
      ''
        if [ -e ${doc}/${redirectTo}/index.html ]; then
        ${redirect}else
        ${list}fi
      '';

  /*
    The API documentation of the workspace member `packageId`, built in the
    graph `buildGraph` (that of `build`), see `memberTestingIn`:

    * `doc`: the docs of the member (its library and binaries), like `cargo
      doc --no-deps`.
    * `docWithDependencies`: the docs of the member and of its transitive
      normal dependencies, like `cargo doc`.
    * `check`: the `docs` check, `doc` with its lints uncapped and
      `checks.docs.args` after its flags.

    All with the member's `doc.features`.
  */
  memberDocsIn =
    {
      packageId,
      buildGraph,
      checkArgs ? [ "-Dwarnings" ],
    }:
    let
      graph = docGraphOf { inherit packageId buildGraph; };
      crate = graph.crates.${packageId};
      entriesWith =
        withDependencies:
        docCrates {
          inherit graph packageId withDependencies;
        };
    in
    {
      doc = docTree {
        name = "${crate.name}-doc";
        entries = entriesWith false;
      };
      docWithDependencies = docTree {
        name = "${crate.name}-doc-with-dependencies";
        entries = entriesWith true;
      };
      check = docTree {
        name = "${crate.name}-docs";
        entries = entriesWith false;
        rootArgs = checkArgs;
        # Like clippy: lints fire and `deny` fails, also with a `capLints`
        # of "warn".
        rootCapLints = "forbid";
      };
    };

  # `doc` of the workspace member `packageId`, see `memberDocsIn`.
  memberDoc = packageId: (memberTesting packageId).docs.doc;

  # `docWithDependencies` of the workspace member `packageId`, see
  # `memberDocsIn`.
  memberDocWithDependencies = packageId: (memberTesting packageId).docs.docWithDependencies;

  /*
    The crate graph that the workspace members `packageIds` are documented
    in together (`allWorkspaceMembersDoc`), as `cargo doc --workspace`
    resolves the features once for all members: every member with its
    `doc.features` (those of `build`, `rootFeatures`, for `"build"`), as
    `mergeWorkspaceFeaturesByKind` resolves the features of the workspace,
    whatever `featureUnification` is. With all members documented with the
    features of `build` and featureUnification = "workspace" (or
    "metadata"), that's the graph of `build` of all members,
    `workspaceBuiltRustCrates.build`. With "package", crates whose features
    differ from those of a member's `build` are built again for the docs,
    the others have the same derivations as in `build`.
  */
  workspaceDocGraph =
    packageIds:
    let
      docFeatures = lib.genAttrs packageIds docFeaturesOf;
      ownFeatures = lib.filterAttrs (_: features: features != null) docFeatures;
      runTests = false;
    in
    # `docFeaturesOf` fails for `doc.features` with "metadata".
    builtins.deepSeq docFeatures (
      if ownFeatures == { } && featureUnification != "package" then
        workspaceBuiltRustCrates.build
      else
        builtRustCratesGraph {
          crateConfigs = crates;
          buildRustCrateForPkgsFunc = buildRustCrateForPkgsWithOverrides defaultCrateOverrides;
          makeTarget = makeDefaultTarget;
          withDevDependencies = _: false;
          profile = graphCargoProfile {
            name = defaultCargoProfileFor runTests;
            inherit runTests;
            apply = cargoProfilesApplyByDefaultFor runTests;
          };
          mergedFeatures = mergeWorkspaceFeaturesByKind {
            inherit runTests;
            target = makeDefaultTarget stdenv.hostPlatform // {
              test = runTests;
            };
            hostTarget = makeDefaultTarget stdenv.buildPlatform;
            # All members, as for `build`, and those of `packageIds` that
            # aren't.
            memberIds = lib.unique (workspaceMemberIds ++ packageIds);
            memberFeatures = ownFeatures;
          };
        }
    );

  /*
    The API docs of the workspace members `packageIds` and of their
    transitive normal dependencies in one tree, like `cargo doc
    --workspace` (`allWorkspaceMembersDoc`): resolved together in
    `workspaceDocGraph`, each member documented as in its `doc` (also with
    `doc.includeInDependents = false`; a library with `doc = false` isn't,
    its binaries are), the dependencies as in `docWithDependencies`, and of
    the crates with the same library name a member wins (see
    `docCratesOfRoots`). `index.html` redirects to the docs of the library
    of `rootPackageId` (the root crate, if any), otherwise it lists the
    members' docs.
  */
  workspaceDoc =
    {
      packageIds,
      rootPackageId ? null,
    }:
    let
      graph = workspaceDocGraph packageIds;
      entries = docCratesOfRoots {
        roots = map (packageId: {
          inherit packageId;
          graph = rootGraphOf crates packageId graph;
        }) packageIds;
        withDependencies = true;
      };
      # The directory of the docs of the library, unless it has `doc =
      # false` (another crate may have its name).
      libDirsOf = packageId: lib.optional (crates.${packageId}.libDoc or true) (docLibNameOf packageId);
      binNamesOf =
        packageId:
        let
          crateConfig = crates.${packageId};
        in
        map (name: lib.replaceStrings [ "-" ] [ "_" ] name) (
          [ crateConfig.crateName ]
          ++ map (bin: bin.name) (
            builtins.filter (bin: bin ? name && bin.name != ",") (crateConfig.crateBin or [ ])
          )
        );
    in
    docTree {
      name = "all-workspace-members-doc";
      inherit entries;
      indexScript = docIndexScript {
        redirectTo =
          if rootPackageId != null && builtins.elem rootPackageId packageIds then
            builtins.head (libDirsOf rootPackageId ++ binNamesOf rootPackageId)
          else
            null;
        links = lib.unique (
          lib.concatMap (packageId: libDirsOf packageId ++ binNamesOf packageId) packageIds
        );
      };
    };

  /*
    The `fmt` check of a workspace member: `rustfmt --check` on the root
    files of all its targets, as `cargo metadata` lists them and Cargo.nix
    records them (`sourceRoots`), which formats the modules they declare,
    too, like `cargo fmt --check -p <name>`. In the
    crate's directory in `crate.src`, its normal build's source, so that it
    sees what is built. Without `cargo metadata`, which would need the
    workspace's Cargo.toml, except to find the crate's directory if it is
    unknown (`workspace_member = null`), as buildRustCrate does.

    rustfmt finds `rustfmt.toml` (or `.rustfmt.toml`) in the directories of
    the files and above them, as far as the source goes. As a member's
    source usually is only its directory, a file in a directory above it in
    the workspace (e.g. at the workspace root), if the source of local
    crates is a path, is passed with `--config-path` unless the crate's
    directory has one.
  */
  fmtCheck =
    {
      crate,
      crateConfig,
      rustfmt,
    }:
    let
      # The crate's directory in its source: buildRustCrate changes into
      # `workspace_member`, or finds the directory at build time if it is
      # `null` (see `crateTestBuild`).
      member = crate.workspace_member or ".";
      # The root files of all targets, as `cargo fmt` formats them.
      roots =
        crateConfig.sourceRoots
          or (throw "crate2nix: the `fmt` check of ${crate.crateName} needs a Cargo.nix generated by crate2nix 0.16.0 or later; regenerate it");
      local = crateConfig.localCrate or { };
      # The directories above the crate's directory up to that of Cargo.nix.
      parents =
        let
          components = lib.filter (c: c != "" && c != ".") (lib.splitString "/" (local.relativePath or ""));
          depth = builtins.length components;
        in
        # Not for a crate outside of the directory of Cargo.nix.
        if local ? src && builtins.isPath local.src && !(lib.elem ".." components) then
          builtins.genList (n: lib.foldl' (dir: _: builtins.dirOf dir) local.src (lib.range 0 n)) depth
        else
          [ ];
      # In rustfmt's order.
      configFiles = lib.concatMap (dir: [
        (dir + "/.rustfmt.toml")
        (dir + "/rustfmt.toml")
      ]) parents;
      configFile = lib.findFirst builtins.pathExists null configFiles;
    in
    pkgs.buildPackages.runCommand "${crate.name}-fmt"
      {
        inherit (crate) src;
        nativeBuildInputs = [
          rustfmt
        ]
        ++ lib.optionals (member == null) [
          pkgs.buildPackages.cargo
          pkgs.buildPackages.jq
        ];
      }
      ''
        cd "$src"
        ${
          if member == null then
            ''
              # As buildRustCrate searches it (with `cargo metadata`): the
              # first Cargo.toml of the crate; others that cargo can't read
              # don't matter.
              dir=""
              while read -r manifest; do
                path=$(cargo metadata --no-deps --format-version 1 --offline --manifest-path "$manifest" 2>/dev/null |
                  jq -r --arg name ${lib.escapeShellArg crate.crateName} '.packages[] | select(.name == $name) | .manifest_path' |
                  head -n1) || true
                if [ -n "$path" ]; then
                  dir=$path
                  break
                fi
              done < <(find -L . -name Cargo.toml | sort)
              if [ -z "$dir" ]; then
                echo "crate2nix: no Cargo.toml of ${crate.crateName} in its source" >&2
                exit 1
              fi
              cd "$(dirname "$dir")"
            ''
          else
            "cd ${lib.escapeShellArg member}"
        }

        # The roots in the source; e.g. a source filter may leave out
        # `tests/`.
        roots=()
        for f in ${lib.escapeShellArgs roots}; do
          if [ -e "$f" ]; then
            roots+=("$f")
          else
            echo "crate2nix: $f is not in the source of ${crate.crateName}, not checked" >&2
          fi
        done
        args=(--check --edition ${lib.escapeShellArg (crateConfig.edition or "2015")})
        ${lib.optionalString (configFile != null) ''
          if [ ! -e rustfmt.toml ] && [ ! -e .rustfmt.toml ]; then
            args+=(--config-path ${configFile})
          fi
        ''}
        # (Not the length of the array with a hash in braces: that starts a
        # comment of Tera, which renders this file into Cargo.nix.)
        set -- "''${roots[@]}"
        if [ $# -gt 0 ]; then
          if ! rustfmt "''${args[@]}" "$@" >$out 2>&1; then
            cat $out >&2
            exit 1
          fi
          cat $out
        else
          touch $out
        fi
      '';

  /*
    The rustc flags of a `[lints]` table, as buildRustCrate's
    `lintsToRustcFlags` makes them (which it doesn't export): sorted by
    priority, so that later flags override earlier ones.
  */
  lintsToRustcFlags =
    lints:
    let
      levelFlag = {
        allow = "-A";
        warn = "-W";
        force-warn = "--force-warn";
        deny = "-D";
        forbid = "-F";
      };
      normalize = val: { priority = 0; } // (if builtins.isString val then { level = val; } else val);
      entries = lib.concatLists (
        lib.mapAttrsToList (
          tool:
          lib.mapAttrsToList (
            name: val:
            let
              e = normalize val;
            in
            {
              inherit (e) priority;
              flag = "${levelFlag.${e.level}} ${if tool == "rust" then "" else "${tool}::"}${name}";
            }
          )
        ) lints
      );
    in
    map (e: e.flag) (lib.sort (a: b: a.priority < b.priority) entries);

  /*
    The checks of the workspace members `members` (`{ <name> = { checks;
    ... }; }`, as `workspaceMembers`), flat for a flake's `checks`:
    `"<member>-<check>"`.
  */
  flatChecks =
    members:
    lib.concatMapAttrs (
      name: member:
      lib.concatMapAttrs (
        check: value:
        # `testTargets.<kind>.<target>`: `<member>-test-<kind>-<target>`.
        if check == "testTargets" then
          lib.concatMapAttrs (
            kind: lib.mapAttrs' (target: lib.nameValuePair "${name}-test-${kind}-${target}")
          ) value
        # `testGroups.<group>`: `<member>-test-group-<group>`.
        else if check == "testGroups" then
          lib.mapAttrs' (group: lib.nameValuePair "${name}-test-group-${group}") value
        else if check == "testGroupsDisjoint" then
          { "${name}-test-groups-disjoint" = value; }
        else
          { "${name}-${check}" = value; }
      ) member.checks
    ) members;

  /*
    The checks of the workspace members `members` (`{ <name> = packageId;
    }`), flat as `flatChecks` names them: the same derivations as the
    `memberChecks` of each member, but with featureUnification = "package"
    built from one crate table for all members, `build` and tests (see
    `sharedRootGraphs`): each crate that several members (or the graphs of
    `build` and of the tests of a member) have in common is instantiated
    once. Evaluating any one check evaluates the crate graphs of all
    members. With featureUnification = "workspace", the members share
    `workspaceBuiltRustCrates` anyway.
  */
  sharedMemberChecks =
    members:
    let
      packageIds = builtins.attrValues members;
      enabledOf =
        packageId: if usesCrate2nixConfig then crate2nixConfigResolved.checksFor packageId else { };
      # Whether `packageId` has any checks, which use its graphs (as
      # `usesTestGraph`, only an optimization).
      hasChecks =
        packageId: builtins.any (check: check.enable or false) (builtins.attrValues (enabledOf packageId));
      # Whether the checks of `packageId` use its test graph (see
      # `memberTestingIn`). Only an optimization: the graphs of other
      # members are built on their own.
      usesTestGraph =
        packageId:
        let
          enabled = enabledOf packageId;
        in
        (
          canRunTestsOf packageId
          && (
            enabled.tests.enable or false
            || enabled.doctests.enable or false
            || enabled.testTargets.enable or false
            || enabled.testGroups.enable or false
          )
        )
        || (enabled.clippy.enable or false && enabled.clippy.tests or false);
      shared = sharedRootGraphs {
        roots = {
          build = builtins.filter hasChecks packageIds;
          test = builtins.filter usesTestGraph packageIds;
        };
        features = rootFeatures;
        buildRustCrateForPkgsFunc = buildRustCrateForPkgsWithOverrides defaultCrateOverrides;
      };
      testingOf =
        packageId:
        if featureUnification != "package" then
          memberTesting packageId
        else
          memberTestingIn {
            inherit packageId;
            graphWith =
              runTests:
              shared.${if runTests then "test" else "build"}.${packageId} or (builtRustCratesWithFeatures {
                inherit packageId runTests;
                features = rootFeatures;
              });
          };
    in
    flatChecks (lib.mapAttrs (_: packageId: { inherit (testingOf packageId) checks; }) members);

  /*
    The test build of the workspace member `packageId`, as `testBuildOnly`
    of `cargoNix` builds it, with its test graph `testGraph` (see
    `memberTestingIn`).
  */
  memberTestBuildOnlyIn =
    { packageId, testGraph }:
    crateTestBuild {
      testCrate = testGraph.crates.${packageId};
      crateConfig = crates.${packageId} or { };
      manifestDirInStore = testManifestDirInStore packageId;
    };

  /*
    The test builds of the workspace members `members` (`{ <name> =
    packageId; }`), by name: the same derivations as `testBuildOnly` of each
    member, but with featureUnification = "package" built from one crate
    table for all members (see `sharedRootGraphs`), as `sharedMemberChecks`
    builds the checks. Evaluating any one of them evaluates the test graphs of
    all members. With featureUnification = "workspace", the members share
    `workspaceBuiltRustCrates` anyway.
  */
  sharedMemberTestBuilds =
    members:
    let
      shared = sharedRootGraphs {
        roots = {
          build = [ ];
          test = builtins.attrValues members;
        };
        features = rootFeatures;
        buildRustCrateForPkgsFunc = buildRustCrateForPkgsWithOverrides defaultCrateOverrides;
      };
      testGraphOf =
        packageId:
        if featureUnification != "package" then
          builtRustCratesWithFeatures {
            inherit packageId;
            runTests = true;
            features = rootFeatures;
          }
        else
          shared.test.${packageId};
    in
    lib.mapAttrs (
      _: packageId:
      memberTestBuildOnlyIn {
        inherit packageId;
        testGraph = testGraphOf packageId;
      }
    ) members;

  /*
    The resolved features of the crates in the closure of the root crate
    `packageId`, as `builtRustCratesWithFeatures` builds them: resolved for
    this root alone with featureUnification = "package", together with all
    workspace members with "workspace".

    `args` are the arguments of `builtRustCratesWithFeatures`; whether
    `crateConfigs` and `makeTarget` are given matters, as only the defaults
    can use the shared `workspaceMergedFeatures`.
  */
  rootMergedFeatures =
    {
      packageId,
      features,
      crateConfigs ? crates,
      runTests,
      makeTarget ? makeDefaultTarget,
      ...
    }@args:
    assert (
      lib.assertOneOf "featureUnification" featureUnification [
        "package"
        "workspace"
        "metadata"
      ]
    );
    let
      target = makeTarget stdenv.hostPlatform // {
        test = runTests;
      };
      hostTarget = makeTarget stdenv.buildPlatform;
    in
    if featureUnification == "metadata" then
      checkMetadataFeatures features (metadataMergedFeatures crateConfigs)
    else if featureUnification == "package" then
      mergePackageFeaturesByKind (
        args
        // {
          rootPackageId = packageId;
          inherit target hostTarget;
        }
      )
    else if usesWorkspaceMergedFeatures args then
      if runTests then workspaceMergedFeatures.test else workspaceMergedFeatures.build
    else
      mergeWorkspaceFeaturesByKind {
        inherit
          crateConfigs
          packageId
          features
          target
          hostTarget
          runTests
          ;
      };

  /*
    Whether a build with the arguments `args` of `builtRustCratesWithFeatures`
    uses `workspaceMergedFeatures` with featureUnification = "workspace": every
    workspace member built with rootFeatures and the default `crateConfigs`
    and `makeTarget` does.
  */
  usesWorkspaceMergedFeatures =
    { packageId, features, ... }@args:
    features == rootFeatures
    && builtins.elem packageId workspaceMemberIds
    && !(args ? crateConfigs)
    && !(args ? makeTarget);

  /*
    Returns an attr set with packageId mapped to the result of buildRustCrateForPkgsFunc
    for the corresponding crate.

    `buildRustCrateForPkgsFunc` defaults to `buildRustCrateForPkgs` with the
    `defaultCrateOverrides` of this file.
  */
  builtRustCratesWithFeatures =
    {
      packageId,
      features,
      crateConfigs ? crates,
      buildRustCrateForPkgsFunc ? buildRustCrateForPkgsWithOverrides defaultCrateOverrides,
      runTests,
      makeTarget ? makeDefaultTarget,
      # The name of the cargo profile to build with.
      cargoProfile ? defaultCargoProfileFor runTests,
    }@args:
    assert (builtins.isAttrs crateConfigs);
    assert (builtins.isString packageId);
    assert (builtins.isList features);
    assert (builtins.isAttrs (makeTarget stdenv.hostPlatform));
    assert (builtins.isBool runTests);
    assert (
      lib.assertOneOf "featureUnification" featureUnification [
        "package"
        "workspace"
        "metadata"
      ]
    );
    let
      # With featureUnification = "workspace", all workspace members built
      # with the defaults resolve the same features, so their crates have
      # the same derivations: share them (see `workspaceBuiltRustCrates`).
      applyProfile = cargoProfilesApplyFor runTests (args ? cargoProfile);
      usesWorkspaceBuiltRustCrates =
        featureUnification != "package"
        && usesWorkspaceMergedFeatures args
        && !(args ? buildRustCrateForPkgsFunc)
        && cargoProfile == defaultCargoProfileFor runTests
        && applyProfile == cargoProfilesApplyByDefaultFor runTests;
      shared = if runTests then workspaceBuiltRustCrates.test else workspaceBuiltRustCrates.build;
      # No crate of the graph has its dev-dependencies: a crate that depends
      # back on the tested member, such as a dev-dependency, gets the member
      # without them, as with cargo.
      graph = rootGraphOf crateConfigs packageId (
        if usesWorkspaceBuiltRustCrates then
          shared
        else
          builtRustCratesGraph {
            inherit crateConfigs buildRustCrateForPkgsFunc makeTarget;
            mergedFeatures = rootMergedFeatures args;
            withDevDependencies = _: false;
            profile = graphCargoProfile {
              name = cargoProfile;
              inherit runTests;
              apply = applyProfile;
            };
          }
      );
    in
    if !runTests then
      graph
    else
      # Only the tested member gets its dev-dependencies.
      graph
      // {
        crates = graph.crates // {
          ${packageId} = buildCrateInGraph {
            inherit graph crateConfigs packageId;
            withDevDependencies = true;
          };
        };
      };

  /*
    The graph that the root crate `packageId` is built in: `graph`, the graph
    for the target, or for a proc-macro `graph.build`, that of the crates that
    run during the build. Like cargo, which builds the library of a proc-macro
    for the host also if it is built directly: its build is the one that the
    crates that depend on it use.

    Unlike cargo, the other targets of the package are built for the build
    platform, too: there is one derivation for the whole package.
  */
  rootGraphOf =
    crateConfigs: packageId: graph:
    if crateConfigs.${packageId}.procMacro or false then
      builtins.seq (procMacroBinsChecked.${packageId} or true) graph.build
    else
      graph;

  # `true` for each crate, with a warning when it is first used (once for all
  # graphs) if it is a proc-macro with binaries and cross-compiled.
  procMacroBinsChecked = lib.mapAttrs (
    _: crateConfig:
    let
      bins = map (bin: bin.name or crateConfig.crateName) (
        builtins.filter (bin: (bin.name or "") != ",") (crateConfig.crateBin or [ ])
      );
    in
    if isCrossCompiling && crateConfig.procMacro or false && bins != [ ] then
      lib.warn (
        "crate2nix: the binaries of the proc-macro package `${crateConfig.crateName}` "
        + "(${lib.concatMapStringsSep ", " (bin: "`${bin}`") bins}) are built for the build platform, "
        + "not for ${stdenv.hostPlatform.config}. Move them to a package of their own."
      ) true
    else
      true
  ) crates;

  /*
    The crate derivations of the workspace members built with
    featureUnification = "workspace" and the defaults, for normal and for test
    builds, memoized together for all members: evaluating several members
    instantiates the crates they share only once. Evaluating one member
    instantiates only the crates it depends on.

    In the `test` graph no crate has its dev-dependencies;
    `builtRustCratesWithFeatures` adds the tested member with them. A crate
    that depends back on the tested member, such as a dev-dependency, gets the
    member without its dev-dependencies, as with cargo.
  */
  workspaceBuiltRustCrates =
    let
      graphFor =
        runTests: mergedFeatures:
        builtRustCratesGraph {
          inherit mergedFeatures;
          crateConfigs = crates;
          buildRustCrateForPkgsFunc = buildRustCrateForPkgsWithOverrides defaultCrateOverrides;
          makeTarget = makeDefaultTarget;
          withDevDependencies = _: false;
          profile = graphCargoProfile {
            name = defaultCargoProfileFor runTests;
            inherit runTests;
            apply = cargoProfilesApplyByDefaultFor runTests;
          };
        };
    in
    {
      build = graphFor false workspaceMergedFeatures.build;
      test = graphFor true workspaceMergedFeatures.test;
    };

  /*
    The memoized derivations of all `crateConfigs` with the resolved features
    `mergedFeatures` (`{ target; host; }`, see `mergePackageFeaturesByKind`),
    built for `pkgs` with the cargo profile `profile` (see
    `graphCargoProfile`): `{ crates; target; features; build; pkgs; context;
    forHost; profile; }` (`context` is the `cratePkgsContext` of `pkgs`), where `build` is the same for the crates built for the build
    platform (proc-macros, build dependencies and their dependencies), with
    the `host` features. `withDevDependencies packageId` tells whether that
    crate gets its dev-dependencies (only in the graph for the target).
  */
  builtRustCratesGraph =
    {
      crateConfigs,
      buildRustCrateForPkgsFunc,
      makeTarget,
      mergedFeatures,
      withDevDependencies,
      profile,
    }:
    let
      # `context` is the `cratePkgsContext` of the package set: within this
      # call, the graphs for the same package set share it.
      mkBuiltByPackageIdByPkgs =
        context: forHost:
        let
          inherit (context) pkgs;
          self = {
            crates = lib.mapAttrs (
              packageId: _value:
              buildCrateInGraph {
                graph = self;
                inherit crateConfigs packageId;
                withDevDependencies = !forHost && withDevDependencies packageId;
              }
            ) crateConfigs;
            inherit
              pkgs
              context
              forHost
              profile
              ;
            target = makeTarget pkgs.stdenv.hostPlatform;
            features = if forHost then mergedFeatures.host else mergedFeatures.target;
            build = buildTimeGraph {
              inherit pkgs forHost self;
              separateHost = separateHostCargoProfile profile || crate2nixConfigSplitsRoles;
              mkGraph =
                toBuildPackages: buildPkgs:
                mkBuiltByPackageIdByPkgs (
                  if toBuildPackages then cratePkgsContext buildRustCrateForPkgsFunc buildPkgs else context
                );
            };
          };
        in
        self;
    in
    mkBuiltByPackageIdByPkgs (cratePkgsContext buildRustCrateForPkgsFunc pkgs) false;

  /*
    The build-time crate graph (for proc-macros and build dependencies) of
    the crate graph `self` for `pkgs`; `forHost` tells whether `self` is
    already such a graph. When not cross-compiling, it builds for the same
    `pkgs`: it is `self` unless the build-time crates get features
    (`splitHostFeatures`) or flags (`separateHost`, see
    `separateHostCargoProfile`) of their own and `self` is the graph for the
    target. Otherwise it is built for `pkgs.buildPackages`.
    `mkGraph toBuildPackages pkgs forHost` builds a graph, where
    `toBuildPackages` tells whether `pkgs` is the `buildPackages` of the
    `pkgs` of `self`.
  */
  buildTimeGraph =
    {
      pkgs,
      forHost,
      self,
      mkGraph,
      separateHost,
    }:
    let
      isNative = pkgs.stdenv.buildPlatform.config == pkgs.stdenv.hostPlatform.config;
    in
    if isNative && (forHost || !(splitHostFeatures || separateHost)) then
      self
    else if isNative then
      mkGraph false pkgs true
    else
      mkGraph true pkgs.buildPackages true;

  # The derivation of `packageId` in `graph` (see `builtRustCratesGraph`).
  buildCrateInGraph =
    {
      graph,
      crateConfigs ? crates,
      packageId,
      withDevDependencies,
      # See `buildCrateDerivation`.
      targets ? null,
    }:
    let
      features = graph.features."${packageId}" or [ ];
    in
    buildCrateDerivation {
      inherit
        crateConfigs
        packageId
        features
        targets
        ;
      inherit (graph) context profile forHost;
      isTestRoot = withDevDependencies;
      enabled = enabledCrateDependencies {
        inherit
          crateConfigs
          packageId
          features
          graph
          withDevDependencies
          ;
      };
      dependencyDerivation =
        forBuild: dependency: (if forBuild then graph.build else graph).crates.${dependency.packageId};
    };

  /*
    Like `builtRustCratesWithFeatures`, but for several root crates at once:
    returns an attr set mapping each of `packageIds` to the derivation of that
    root crate, with its dev-dependencies if `runTests` (the derivation that
    `builtRustCratesWithFeatures` returns for it). See `sharedRootGraphs`,
    which can also build the roots and their tests together.

    Trade-off: forcing any one root evaluates the closures of all roots. Use
    this when all of them are needed anyway. The generated Cargo.nix uses it
    for `allWorkspaceMembers` and `allWorkspaceMembers.members`.
  */
  builtRustCratesForRoots =
    {
      packageIds,
      features,
      crateConfigs ? crates,
      buildRustCrateForPkgsFunc,
      runTests,
      makeTarget ? makeDefaultTarget,
      cargoProfile ? defaultCargoProfileFor runTests,
    }@args:
    assert (builtins.isList packageIds);
    assert (builtins.isBool runTests);
    let
      kind = if runTests then "test" else "build";
      graphs = sharedRootGraphs (
        builtins.removeAttrs args [
          "packageIds"
          "runTests"
        ]
        // {
          roots = {
            build = if runTests then [ ] else packageIds;
            test = if runTests then packageIds else [ ];
          };
        }
      );
    in
    lib.mapAttrs (packageId: graph: graph.crates.${packageId}) graphs.${kind};

  /*
    The crate graphs of several root crates, sharing the derivations of the
    crates they have in common: `roots.build` are built as
    `builtRustCratesWithFeatures { runTests = false; }` builds them,
    `roots.test` with their dev-dependencies, as
    `builtRustCratesWithFeatures { runTests = true; }` does (the test graph).
    Returns `{ build.<packageId> = graph; test.<packageId> = graph; }`, where
    each `graph` is like the graph that `builtRustCratesWithFeatures` returns
    for that root (`{ crates; build; features; target; context; profile;
    forHost; pkgs; }`, see `builtRustCratesGraph`), with the same
    derivations, so that e.g. the checks of `memberTestingIn` can use it.

    `builtRustCratesWithFeatures` memoizes per root, so building N roots that
    share most of their dependency graph instantiates each shared crate N
    times, and again in the test graph of each root. Here every root still
    gets its features resolved exactly as `builtRustCratesWithFeatures`
    resolves them (see `rootMergedFeatures`); what is shared between the
    roots, and between the graphs of `build` and of the tests, is the
    instantiation of the crate derivations.

    Within one call, a crate's derivation is determined by
      * its packageId (crate config and source),
      * the package set it is built for (host graph, or the build graph of
        proc-macros and build dependencies when cross-compiling),
      * its resolved features and whether dev-dependencies are wired in,
      * the derivations of its enabled dependencies,
      * whether it is in a test graph, if that makes a difference: if the
        cargo profile of the tests gives crates other flags than that of
        `build`, or crate2nixConfig has `test.build` settings (see
        `profileInputs`).
    (`buildRustCrateForPkgsFunc`, `crateConfigs`, the name of the cargo
    profile and `targetFeatures` are the same for every root; whether a crate
    is built for the build platform matters only if the profile or
    crate2nixConfig gives such crates other flags or settings.) Each crate of
    each root is keyed by a hash of exactly these inputs, using the keys of
    its dependencies for the dependencies. `builtins.genericClosure`
    collects the union of all roots' closures, deduplicating on the key, and
    each distinct key is instantiated once. A crate whose features differ
    between two roots gets two keys and two derivations, as it does with
    per-root memoization, so every derivation is identical to the one
    `builtRustCratesWithFeatures` returns for that root.

    Trade-off: forcing any derivation evaluates the closures of all roots.
    Use this when all of them are needed anyway, as for
    `allWorkspaceMembers` and `allWorkspaceMembersChecks`.
  */
  sharedRootGraphs =
    {
      roots,
      features,
      crateConfigs ? crates,
      buildRustCrateForPkgsFunc,
      makeTarget ? makeDefaultTarget,
      # The profile of both graphs; by default, `defaultCargoProfile` for
      # `build` and `defaultTestCargoProfile` for the tests.
      cargoProfile ? null,
      exportGraph ? false,
      # Return the crates of all graphs as a list of `{ packageId; graph;
      # attrs; }` instead, for `devInputs`: with `attrs`, what
      # `buildCrateDerivation` returns with `attrsOnly`, not built. The roots
      # come first.
      exportCrates ? false,
    }@args:
    assert (builtins.isAttrs crateConfigs);
    assert (builtins.isList roots.build);
    assert (builtins.isList roots.test);
    assert (builtins.isList features);
    assert (builtins.isAttrs (makeTarget stdenv.hostPlatform));
    assert (
      lib.assertOneOf "featureUnification" featureUnification [
        "package"
        "workspace"
        "metadata"
      ]
    );
    let
      # The cargo profiles of the graphs of `build` and of the tests.
      profiles = lib.genAttrs [ "build" "test" ] (
        kind:
        graphCargoProfile {
          name = if args ? cargoProfile then cargoProfile else defaultCargoProfileFor (kind == "test");
          runTests = kind == "test";
          apply = cargoProfilesApplyFor (kind == "test") (args ? cargoProfile);
        }
      );
      # What makes the derivation of a crate in a graph with `profile`
      # depend on the profile: the flags of `crateCargoProfileAttrs`
      # (`unwind` only for `panic = "abort"`), and `forTests` for
      # crate2nixConfig (`configArgs` of `buildCrateDerivation`), whose
      # `test.build` settings apply in the test graph. With an older
      # crate2nixConfig library, which can't tell, as if there were such
      # settings.
      profileInputs = profile: {
        inherit (profile) apply release;
        settings = builtins.removeAttrs profile.settings [ "inherits" ];
        panicAbort = !profile.unwind && (profile.settings.panic or "unwind") == "abort";
        testBuildSettings =
          profile.unwind && usesCrate2nixConfig && (crate2nixConfigResolved.hasTestBuildSettings or true);
      };
      # Whether crates are built the same in both graphs, so that they can
      # share derivations. Functions in the settings compare unequal: then
      # they don't.
      sameInBothGraphs = profileInputs profiles.build == profileInputs profiles.test;
      # The `cratePkgsContext` of `pkgs`, with that of its `buildPackages`
      # as `build` (and so on, lazily): shared by the graphs of all roots.
      contexts =
        let
          mk = pkgs: {
            context = cratePkgsContext buildRustCrateForPkgsFunc pkgs;
            build = mk pkgs.buildPackages;
          };
        in
        mk pkgs;
      # The per-root counterpart of `builtRustCratesGraph`, with crate keys
      # in place of crate derivations, for the graph of `build` or (with
      # `runTests`) of the tests. `depth` counts `buildPackages` steps from
      # `pkgs`; as every root starts from the same `pkgs`, it identifies the
      # package set across roots.
      keyedGraphForRoot =
        runTests: rootPackageId:
        let
          profile = if runTests then profiles.test else profiles.build;
          # Export the roles separately even when they would share a
          # derivation: the graph describes their usage, not just their build.
          separateHost =
            exportGraph || exportCrates || separateHostCargoProfile profile || crate2nixConfigSplitsRoles;
          # Which graph the crates are in, as far as their derivations
          # differ (see `profileInputs`).
          # Only with roots in both graphs: otherwise, the test profile
          # isn't needed.
          graphKind =
            if exportGraph then
              runTests
            else if roots.build == [ ] || roots.test == [ ] || sameInBothGraphs then
              null
            else
              runTests;
          # Resolved exactly as `builtRustCratesWithFeatures` resolves
          # them for this root, honouring `featureUnification`.
          mergedFeatures = rootMergedFeatures (
            builtins.removeAttrs args [
              "roots"
              "exportGraph"
              "exportCrates"
            ]
            // {
              packageId = rootPackageId;
              inherit runTests;
            }
          );
          mkKeyedGraph =
            depth: contexts: forHost:
            let
              inherit (contexts.context) pkgs;
              self = {
                inherit
                  pkgs
                  rootPackageId
                  runTests
                  forHost
                  profile
                  ;
                inherit (contexts) context;
                target = makeTarget pkgs.stdenv.hostPlatform;
                build = buildTimeGraph {
                  inherit
                    pkgs
                    forHost
                    self
                    separateHost
                    ;
                  # `contexts.build` is the context of `pkgs.buildPackages`,
                  # the package set that `buildTimeGraph` passes.
                  mkGraph =
                    toBuildPackages: _pkgs:
                    if toBuildPackages then mkKeyedGraph (depth + 1) contexts.build else mkKeyedGraph depth contexts;
                };
                featuresByPackageId = if forHost then mergedFeatures.host else mergedFeatures.target;
                features = packageId: self.featuresByPackageId.${packageId} or [ ];
                # The enabled dependencies of `packageId`, with its
                # dev-dependencies if `withDevDependencies`.
                enabledFor =
                  withDevDependencies: packageId:
                  enabledCrateDependencies {
                    inherit crateConfigs packageId withDevDependencies;
                    graph = self;
                    features = self.features packageId;
                  };
                # No crate of the graph has its dev-dependencies: a crate
                # that depends back on the tested root, such as a
                # dev-dependency, gets the root without them, as with cargo.
                # The tested root with them is `node true rootPackageId`.
                enabled = lib.mapAttrs (packageId: _: self.enabledFor false packageId) crateConfigs;
                # The enabled dependencies `enabled` of a crate as
                # `{ graph; packageId; }`, routed to graphs as in
                # `buildCrateDerivation`.
                edgesOf = enabled: {
                  dependencies = map (dependency: {
                    graph = if isProcMacroDependency crateConfigs dependency then self.build else self;
                    inherit (dependency) packageId;
                  }) enabled.dependencies;
                  buildDependencies = map (dependency: {
                    graph = self.build;
                    inherit (dependency) packageId;
                  }) enabled.buildDependencies;
                };
                keyOf =
                  withDevDependencies: packageId: edges:
                  let
                    keysOf = map ({ graph, packageId }: graph.keys.${packageId});
                  in
                  builtins.hashString "sha256" (
                    builtins.toJSON [
                      depth
                      (forHost && separateHost)
                      graphKind
                      packageId
                      (self.features packageId)
                      withDevDependencies
                      (keysOf edges.dependencies)
                      (keysOf edges.buildDependencies)
                    ]
                  );
                keys = lib.mapAttrs (
                  packageId: _: self.keyOf false packageId (self.edgesOf self.enabled.${packageId})
                ) crateConfigs;
                # The crate `packageId`, with its dev-dependencies if
                # `withDevDependencies`, as `{ key; graph; packageId;
                # withDevDependencies; enabled; edges; }`.
                node =
                  withDevDependencies: packageId:
                  let
                    enabled = if withDevDependencies then self.enabledFor true packageId else self.enabled.${packageId};
                    edges = self.edgesOf enabled;
                  in
                  {
                    key = if withDevDependencies then self.keyOf true packageId edges else self.keys.${packageId};
                    graph = self;
                    inherit
                      packageId
                      withDevDependencies
                      enabled
                      edges
                      ;
                  };
                # The graph as `builtRustCratesGraph` returns it, with the
                # shared derivations.
                view = {
                  inherit pkgs forHost profile;
                  inherit (contexts) context;
                  inherit (self) target;
                  features = self.featuresByPackageId;
                  build = self.build.view;
                  crates = lib.mapAttrs (packageId: _: derivationIn self packageId) crateConfigs;
                };
              };
            in
            self;
        in
        rootGraphOf crateConfigs rootPackageId (mkKeyedGraph 0 contexts false);

      graphs = {
        build = lib.genAttrs roots.build (keyedGraphForRoot false);
        test = lib.genAttrs roots.test (keyedGraphForRoot true);
      };
      # The root crate of `graph`, with its dev-dependencies in the test
      # graph.
      rootNode = graph: graph.node graph.runTests graph.rootPackageId;

      # One item per distinct key, reached from any root. `graph` is the
      # graph of the first root that reached it; every root reaching the key
      # instantiates the same derivation.
      closure = builtins.genericClosure {
        startSet = map rootNode (builtins.attrValues graphs.build ++ builtins.attrValues graphs.test);
        operator =
          node:
          let
            edges = if exportGraph || exportCrates then exportedEdges node else node.edges;
          in
          map ({ graph, packageId }: graph.node false packageId) (
            edges.dependencies ++ edges.buildDependencies
          );
      };

      settingsOf =
        { graph, packageId, ... }:
        if !usesCrate2nixConfig then
          { }
        else
          crate2nixConfigResolved.settingsFor {
            inherit packageId;
            variant =
              if graph.forHost then
                if graph.profile.unwind then "buildPlatformTests" else "buildPlatform"
              else if graph.profile.unwind then
                "tests"
              else
                "normal";
            usesBuildPackages = graph.forHost && isCrossCompiling;
          };

      exportedEdges =
        node:
        if (settingsOf node).dropDependencies or false then
          {
            dependencies = [ ];
            buildDependencies = [ ];
          }
        else
          node.edges;

      exportNode =
        node:
        let
          inherit (node) graph packageId withDevDependencies;
          features = graph.features packageId;
          config = settingsOf node;
          crate = crateConfigs.${packageId};
          edges = exportedEdges node;
          edgeId = { graph, packageId }: graph.keys.${packageId};
        in
        {
          inherit packageId features withDevDependencies;
          forBuildPlatform = graph.forHost;
          platform = graph.pkgs.stdenv.hostPlatform.config;
          inherit (graph) profile;
          dependencies = lib.zipListsWith (
            dep: edge: dep // { node = edgeId edge; }
          ) node.enabled.dependencies edges.dependencies;
          buildDependencies = lib.zipListsWith (
            dep: edge: dep // { node = edgeId edge; }
          ) node.enabled.buildDependencies edges.buildDependencies;
          inherit config;
          src =
            if (config.src or null) != null then
              config.src
            else if localCratesFileset != null && crate ? localCrate then
              filesetLocalCrateSrc {
                crateConfig = crate;
                inherit packageId features;
              }
            else
              crate.src or null;
        };

      exportedGraph =
        builtins.seq (if usesCrate2nixConfig then crate2nixConfigResolved.validated else true)
          (jsonCrateData {
            schemaVersion = 1;
            inherit
              featureUnification
              resolverVersion
              cargoMetadataFeatureOptions
              targetFeatures
              extraTargetFlags
              ;
            rootFeatures = features;
            roots = lib.mapAttrs (_: lib.mapAttrs (_: graph: (rootNode graph).key)) graphs;
            packages = builtins.listToAttrs (
              map (node: {
                name = node.packageId;
                value = crateConfigs.${node.packageId};
              }) closure
            );
            nodes = builtins.listToAttrs (
              map (node: {
                name = node.key;
                value = exportNode node;
              }) closure
            );
          });

      # The derivation of the crate of `node` (see `node` of the graphs).
      nodeDerivation = nodeDerivationWith { attrsOnly = false; };
      nodeDerivationWith =
        args:
        {
          graph,
          packageId,
          withDevDependencies,
          enabled,
          ...
        }:
        buildCrateDerivation {
          inherit (args) attrsOnly;
          inherit crateConfigs packageId enabled;
          inherit (graph) context profile forHost;
          isTestRoot = withDevDependencies;
          features = graph.features packageId;
          dependencyDerivation =
            # Through `view.crates`, so that crates outside of the closure
            # are memoized per graph, too.
            forBuild: dependency: (if forBuild then graph.build else graph).view.crates.${dependency.packageId};
        };
      derivationsByKey = builtins.listToAttrs (
        map (node: {
          name = node.key;
          value = nodeDerivation node;
        }) closure
      );
      # The derivation of `node`, or of `packageId` in `graph` (without its
      # dev-dependencies). Outside of the closure of the roots (e.g. a crate
      # that the root of a graph doesn't depend on), a derivation of its own.
      derivationOf = node: derivationsByKey.${node.key} or (nodeDerivation node);
      derivationIn =
        graph: packageId:
        derivationsByKey.${graph.keys.${packageId}} or (nodeDerivation (graph.node false packageId));

      # The graph of a root, with the root's derivation with its
      # dev-dependencies in the test graph, as in `builtRustCratesWithFeatures`.
      rootGraph =
        graph:
        if graph.runTests then
          graph.view
          // {
            crates = graph.view.crates // {
              ${graph.rootPackageId} = derivationOf (rootNode graph);
            };
          }
        else
          graph.view;
    in
    if exportGraph then
      exportedGraph
    else if exportCrates then
      map (node: {
        inherit (node) packageId graph;
        attrs = nodeDerivationWith { attrsOnly = true; } node;
      }) closure
    else
      lib.mapAttrs (_: lib.mapAttrs (_: rootGraph)) graphs;

  /*
    `devInputs` of the workspace members `packageIds`, see
    `crate2nixConfigLib.devInputs`: the inputs and environment variables of
    all crates in their test graphs, which have those of the builds and the
    dev-dependencies.
  */
  devInputsOf =
    { name, packageIds }:
    crate2nixConfigLib.devInputs {
      inherit pkgs name;
      buildRustCrate = buildRustCrateForPkgs pkgs;
      crates =
        map
          (
            {
              packageId,
              graph,
              attrs,
            }:
            let
              forBuildPlatform = graph.forHost;
              usesBuildPackages = forBuildPlatform && isCrossCompiling;
            in
            {
              crate = crates.${packageId};
              inherit (attrs) attrs configuredAttrs;
              inherit forBuildPlatform usesBuildPackages;
              config =
                if usesCrate2nixConfig then
                  crate2nixConfigResolved.devInputsFor {
                    inherit packageId forBuildPlatform usesBuildPackages;
                    forTests = true;
                  }
                else
                  null;
              # As `buildRustCrateForPkgsWithOverrides`: nixpkgs' are those
              # of the package set that the crate is built with.
              crateOverrides =
                if isNixpkgsDefaultCrateOverrides defaultCrateOverrides then
                  graph.pkgs.defaultCrateOverrides
                else
                  defaultCrateOverrides;
            }
          )
          (sharedRootGraphs {
            roots = {
              build = [ ];
              test = packageIds;
            };
            features = rootFeatures;
            buildRustCrateForPkgsFunc = buildRustCrateForPkgsWithOverrides defaultCrateOverrides;
            exportCrates = true;
          });
    };

  /*
    The crates of `rustProjectJson` (`rust-project.json` for rust-analyzer),
    as far as they are known without building anything: `{ crates; facts; }`.

    * `crates`: the entries of `crates` in the file, each with two
      attributes that the builder of `rustProjectJsonFor` uses and removes:
      `packageId` and `isBuildScript`. Strings that start with
      `rustProjectSrc` refer to the directory of the crate in its source in
      the store.
    * `facts`: by package id, what the builder adds from other derivations:
      `{ crateName; dir; src; member; buildScript; procMacro; rustcOpts; }`.

    The project has the crates that the workspace members need to build and
    to test on this platform. Every crate appears once, with the features
    that all members and their tests enable together, whatever
    `featureUnification` the builds use, so that rust-analyzer sees one
    consistent graph: uniting only the features of separately resolved
    graphs misses optional dependencies. Also with cargo's resolver "2", the
    crates built for the target and for the build platform aren't separate,
    as with rust-analyzer and cargo.

    `localCratesSrc` is that of Cargo.nix, not the option: the paths of the
    local crates are those of the checkout, relative to the workspace root.
  */
  rustProjectCrates =
    { localCratesSrc }:
    let
      # The graphs with featureUnification = "workspace". Also with another
      # one, crates have the same derivations as in the builds where
      # features and dependencies are the same.
      graphs = workspaceBuiltRustCrates;

      # The features of each crate, resolved together for the target and the
      # build platform.
      unitedFeatures =
        if splitHostFeatures then
          mergeWorkspaceFeatures {
            runTests = true;
            target = makeDefaultTarget stdenv.hostPlatform // {
              test = true;
            };
          }
        else
          graphs.test.features;
      featuresOf = lib.mapAttrs (
        packageId: _:
        sortedUnique (
          unitedFeatures.${packageId} or [ ]
          # What only the build platform enables (cross-compiling).
          ++ graphs.test.features.${packageId} or [ ]
          ++ graphs.test.build.features.${packageId} or [ ]
        )
      ) crates;

      isLocal = packageId: crates.${packageId} ? localCrate;
      isMember = lib.genAttrs workspaceMemberIds (_: true);
      # Whether the crate has a library (known for workspace members).
      hasLib = packageId: crates.${packageId}.hasLib or true;
      libNameOf =
        packageId:
        lib.replaceStrings [ "-" ] [ "_" ] (crates.${packageId}.libName or crates.${packageId}.crateName);

      # A crate in the graph for the target or for the build platform, with
      # its dependencies: `normal`, and for the workspace members `dev` and
      # `build`, as `{ name; packageId; graph; }`, `name` the name in the
      # code.
      nodeOf =
        graph: packageId:
        let
          crateConfig = crates.${packageId};
          member = isMember ? ${packageId};
          enabled = enabledCrateDependencies {
            crateConfigs = crates;
            inherit packageId graph;
            features = featuresOf.${packageId};
            withDevDependencies = false;
          };
          drops = (docBuildSettingsOf { inherit graph packageId; }).dropDependencies or false;
          edges =
            forBuild:
            map (dependency: {
              name = lib.replaceStrings [ "-" ] [ "_" ] (dependency.rename or (libNameOf dependency.packageId));
              inherit (dependency) packageId;
              graph = if forBuild || isProcMacroDependency crates dependency then graph.build else graph;
            });
        in
        {
          key = "${if graph.forHost then "host" else "target"} ${packageId}";
          inherit packageId graph;
          normal = lib.optionals (!drops) (edges false enabled.dependencies);
          dev = lib.optionals (member && !drops) (
            edges false (filterEnabledDependencies {
              dependencies = crateConfig.devDependencies or [ ];
              features = featuresOf.${packageId};
              inherit (graph) target;
              featureMap = crateConfig.features or { };
            })
          );
          build = lib.optionals (member && !drops) (edges true enabled.buildDependencies);
        };
      closure = builtins.genericClosure {
        startSet = map (
          packageId:
          nodeOf (if crates.${packageId}.procMacro or false then graphs.test.build else graphs.test) packageId
        ) workspaceMemberIds;
        operator =
          node:
          map ({ graph, packageId, ... }: nodeOf graph packageId) (node.normal ++ node.dev ++ node.build);
      };
      # By package id: of a crate in both graphs, that for the target.
      nodes = builtins.listToAttrs (
        map (node: lib.nameValuePair node.packageId node) (
          builtins.filter (node: !node.graph.forHost) closure
          ++ builtins.filter (node: node.graph.forHost) closure
        )
      );
      packageIds = lib.unique (map (node: node.packageId) closure);

      # rust-analyzer needs a graph without cycles, and its crate for a
      # library is also that of the unit tests, with the dev-dependencies.
      # So leave out the dev-dependencies of a library that (also through
      # other dev-dependencies) depend on it. Only local crates can, and
      # those that depend on local ones (`[patch]`).
      reachesLocal = lib.mapAttrs (
        packageId: node: isLocal packageId || lib.any (dep: reachesLocal.${dep.packageId}) node.normal
      ) nodes;
      devDependenciesOfLibs =
        let
          reaches =
            added: from: to:
            lib.any ({ key }: key == to) (
              builtins.genericClosure {
                startSet = [ { key = from; } ];
                operator =
                  { key }:
                  map (dep: { key = dep.packageId; }) (
                    builtins.filter (dep: reachesLocal.${dep.packageId}) (nodes.${key}.normal ++ added.${key} or [ ])
                  );
              }
            );
          add =
            added:
            { from, dep }:
            if reachesLocal.${dep.packageId} && reaches added dep.packageId from then
              added
            else
              added // { ${from} = added.${from} or [ ] ++ [ dep ]; };
        in
        lib.foldl' add { } (
          lib.concatMap (
            packageId:
            map (dep: {
              from = packageId;
              inherit dep;
            }) nodes.${packageId}.dev
          ) (builtins.filter hasLib workspaceMemberIds)
        );

      # The derivation whose proc-macro or build script results the project
      # has: that of the builds, unless only the tests need the crate or
      # features of it. Then that of the tests, maybe with their profile.
      derivationOf = packageId: (graphWith packageId).crates.${packageId};
      graphWith =
        packageId:
        let
          inherit (nodes.${packageId}) graph;
          pick = graphs: if graph.forHost then graphs.build else graphs;
          # Not a graph that doesn't use the crate: without its features, it
          # may not compile.
          candidates = builtins.filter (g: g.features ? ${packageId}) [
            (pick graphs.build)
            (pick graphs.test)
            graphs.build.build
            graphs.test.build
          ];
          united = builtins.filter (
            g: sortedUnique g.features.${packageId} == featuresOf.${packageId}
          ) candidates;
        in
        builtins.head (united ++ candidates ++ [ (pick graphs.test) ]);

      # The flags for rustc. Those of crate2nixConfig are arguments of
      # buildRustCrate, except for proc-macros, so the derivation doesn't have
      # them as an attribute.
      rustcOptsOf =
        packageId:
        let
          graph = graphWith packageId;
          fromConfig =
            if usesCrate2nixConfig && !(crates.${packageId}.procMacro or false) then
              crate2nixConfigResolved.argumentListsFor {
                inherit packageId;
                forBuildPlatform = graph.forHost;
                forTests = graph.profile.unwind;
                usesBuildPackages = graph.forHost && isCrossCompiling;
              }
            else
              { };
        in
        graph.crates.${packageId}.extraRustcOpts or [ ] ++ fromConfig.extraRustcOpts or [ ];

      hasBuildScript = packageId: crates.${packageId}.hasBuildScript or false;

      # The directory of the workspace root: the first one that can have a
      # `.cargo/config.toml` (its parents follow), else that of Cargo.nix.
      workspaceRoot =
        if dotCargoConfigDirs != [ ] then builtins.head dotCargoConfigDirs else localCratesSrc "";
      # The directory of a crate: for a local one in the checkout, relative
      # to the workspace root, otherwise `rustProjectSrc`.
      dirOf =
        packageId:
        let
          path = crates.${packageId}.localCrate.relativePath or null;
        in
        if !(isLocal packageId) then
          rustProjectSrc
        else if path != null then
          relativePathFrom (toString workspaceRoot) (toString (localCratesSrc path))
        # Generated with an absolute path.
        else
          toString crates.${packageId}.localCrate.src;
      inDir = dir: path: if dir == "." then path else "${dir}/${path}";

      # The `[env]` of .cargo/config.toml, by whether it wins over the `env`
      # of the crate.
      dotCargoConfigEnv =
        force:
        lib.mapAttrs (_: var: var.value) (
          lib.filterAttrs (_: var: var.force == force) dotCargoConfigResolved.env.vars
        );
      # The names of the attributes that every crate derivation has.
      commonAttrs = rustProjectToolchain.crate.drvAttrs or { };
      envOf =
        packageId:
        let
          crateConfig = crates.${packageId};
          inherit (crateConfig) version;
          withoutBuild = builtins.head (lib.splitString "+" version);
          release = builtins.head (lib.splitString "-" withoutBuild);
          numbers = lib.splitString "." release;
          number = lib.elemAt (
            numbers
            ++ [
              "0"
              "0"
            ]
          );
          drv = derivationOf packageId;
        in
        {
          CARGO_MANIFEST_DIR = dirOf packageId;
          CARGO_PKG_NAME = crateConfig.crateName;
          CARGO_PKG_VERSION = version;
          CARGO_PKG_VERSION_MAJOR = number 0;
          CARGO_PKG_VERSION_MINOR = number 1;
          CARGO_PKG_VERSION_PATCH = number 2;
          CARGO_PKG_VERSION_PRE = lib.removePrefix "-" (lib.removePrefix release withoutBuild);
          CARGO_PKG_AUTHORS = lib.concatStringsSep ":" (crateConfig.authors or [ ]);
          CARGO_PKG_DESCRIPTION = crateConfig.description or "";
          CARGO_PKG_HOMEPAGE = crateConfig.homepage or "";
          CARGO_PKG_REPOSITORY = crateConfig.repository or "";
          CARGO_PKG_LICENSE = crateConfig.license or "";
          CARGO_PKG_LICENSE_FILE = "";
          CARGO_PKG_README = crateConfig.readme or "";
          CARGO_PKG_RUST_VERSION = "";
        }
        // dotCargoConfigEnv false
        # Like the build: the `env` of crate2nixConfig, and the variables
        # that crate overrides add. All attributes of the derivation that
        # are neither those of every crate nor data of the crate.
        // lib.mapAttrs (_: testRunEnvValue) (
          lib.filterAttrs (_: value: value != null && !(builtins.isList value)) (
            removeAttrs (lib.filterAttrs (
              name: _:
              crate2nixConfigLib.isEnvironmentVariable name
              && !(commonAttrs ? ${name})
              && !(crateConfig ? ${name})
            ) (drv.drvAttrs or { })) [ "CARGO_CRATE_NAME" ]
          )
        )
        // dotCargoConfigEnv true;

      libIndex = builtins.listToAttrs (
        lib.imap0 (index: packageId: lib.nameValuePair packageId index) libs
      );
      libs = builtins.filter hasLib packageIds;
      depsTo =
        dependencies:
        map (
          { name, packageId, ... }:
          {
            crate = libIndex.${packageId};
            inherit name;
          }
        ) dependencies;
      # Each name once: a dependency can be listed for several platforms or
      # kinds.
      uniqueByName =
        dependencies:
        builtins.attrValues (
          builtins.listToAttrs (map (dep: lib.nameValuePair dep.name dep) (lib.reverseList dependencies))
        );

      crateEntry =
        packageId:
        {
          name,
          path,
          kind,
          dependencies,
          env ? { },
          isBuildScript ? false,
        }:
        let
          crateConfig = crates.${packageId};
          dir = dirOf packageId;
          excluded =
            if isLocal packageId then
              [
                "target"
                ".git"
                ".jj"
                ".direnv"
                "node_modules"
              ]
            # As rust-analyzer does for the dependencies of cargo packages.
            else
              [
                "tests"
                "examples"
                "benches"
              ];
        in
        {
          inherit packageId isBuildScript;
          display_name = name;
          root_module = inDir dir path;
          edition = crateConfig.edition or "2015";
          inherit (crateConfig) version;
          deps = depsTo (uniqueByName dependencies);
          # As buildRustCrate: without `dep:<name>` and `<name>/<feature>`.
          cfg = map (feature: "feature=${builtins.toJSON feature}") (
            builtins.filter (
              feature: !(lib.hasInfix "/" feature || lib.hasPrefix "dep:" feature)
            ) featuresOf.${packageId}
          );
          env =
            envOf packageId
            // {
              CARGO_CRATE_NAME = lib.replaceStrings [ "-" ] [ "_" ] name;
            }
            // env;
          is_workspace_member = isLocal packageId;
          source = {
            include_dirs = [ dir ];
            exclude_dirs = map (inDir dir) excluded;
          };
          is_proc_macro = kind == "proc-macro";
          # Where cargo runs `rustc`, and so the proc-macros: a relative
          # `CARGO_MANIFEST_DIR` starts here.
          proc_macro_cwd = if isLocal packageId then "." else dir;
        }
        // lib.optionalAttrs (isCrossCompiling && !nodes.${packageId}.graph.forHost && !isBuildScript) {
          target = stdenv.hostPlatform.rust.rustcTargetSpec;
        }
        // lib.optionalAttrs (isMember ? ${packageId}) {
          build = {
            # As cargo's package id specification, for the commands.
            label = "${crateConfig.crateName}@${crateConfig.version}";
            build_file = inDir dir "Cargo.toml";
            # rust-analyzer shows a *Run* button for every `main` function,
            # except in a "lib". So also those whose `main` isn't what
            # `cargo run` runs are "lib".
            target_kind =
              if kind == "test" then
                "test"
              else if kind == "bin" && builtins.length (binsOf crateConfig) == 1 then
                "bin"
              else
                "lib";
          };
        };

      libEntry =
        packageId:
        crateEntry packageId {
          name = libNameOf packageId;
          path = crates.${packageId}.libPath or "src/lib.rs";
          kind = if crates.${packageId}.procMacro or false then "proc-macro" else "lib";
          dependencies = nodes.${packageId}.normal ++ devDependenciesOfLibs.${packageId} or [ ];
        };

      binsOf =
        crateConfig:
        builtins.filter (bin: bin ? path && (bin.name or "") != ",") (crateConfig.crateBin or [ ]);

      # The other targets of a workspace member.
      targetEntries =
        packageId:
        let
          crateConfig = crates.${packageId};
          node = nodes.${packageId};
          dependencies =
            lib.optional (hasLib packageId) {
              name = libNameOf packageId;
              inherit packageId;
            }
            ++ node.normal
            ++ node.dev;
          target =
            kind: env:
            { name, path, ... }:
            crateEntry packageId {
              inherit
                name
                path
                kind
                dependencies
                env
                ;
            };
          # Set by cargo for integration tests and benchmarks.
          binExes = builtins.listToAttrs (
            map (bin: lib.nameValuePair "CARGO_BIN_EXE_${bin.name}" "target/debug/${bin.name}") (
              binsOf crateConfig
            )
          );
          withBinName = kind: { name, ... }@t: target kind { CARGO_BIN_NAME = name; } t;
        in
        map (withBinName "bin") (binsOf crateConfig)
        ++ map (target "test" binExes) (crateConfig.testTargets or [ ])
        ++ map (withBinName "example") (crateConfig.examples or [ ])
        ++ map (target "bench" binExes) (crateConfig.benches or [ ])
        ++ lib.optional (hasBuildScript packageId) (
          crateEntry packageId {
            name = "build_script_build";
            path = crateConfig.build or "build.rs";
            kind = "build-script";
            dependencies = node.build;
            isBuildScript = true;
          }
        );

      facts = lib.genAttrs packageIds (
        packageId:
        let
          crateConfig = crates.${packageId};
          drv = derivationOf packageId;
          rustcOpts = rustcOptsOf packageId;
        in
        {
          inherit (crateConfig) crateName;
          dir = dirOf packageId;
          rustcOpts = lib.optionals (lib.any (lib.hasInfix "--cfg") rustcOpts) rustcOpts;
          buildScript =
            if !(hasBuildScript packageId) then
              null
            # Not the whole crate, which may not compile while you edit it.
            else if isLocal packageId then
              buildScriptResults drv
            else
              lib.getLib drv;
          procMacro = if crateConfig.procMacro or false then lib.getLib drv else null;
        }
        // lib.optionalAttrs (!(isLocal packageId)) {
          src = patchedCrateSrc drv;
          member = drv.workspace_member or ".";
        }
      );
    in
    {
      crates = map libEntry libs ++ lib.concatMap targetEntries workspaceMemberIds;
      inherit facts;
    };

  # Stands for the directory of a crate in its source in the store, see
  # `rustProjectCrates`.
  rustProjectSrc = "@crate2nix-src@";

  # The path `to` relative to the directory `from`, both absolute.
  relativePathFrom =
    from: to:
    let
      segments = path: builtins.filter (segment: segment != "") (lib.splitString "/" path);
      go =
        from: to:
        if from != [ ] && to != [ ] && builtins.head from == builtins.head to then
          go (builtins.tail from) (builtins.tail to)
        else
          map (_: "..") from ++ to;
      relative = go (segments from) (segments to);
    in
    if relative == [ ] then "." else lib.concatStringsSep "/" relative;

  /*
    The source of the crate `drv` (a crate derivation), unpacked and patched
    as for its build, but without building its dependencies. If nothing
    changes the source, the derivation only depends on it: then crates with
    different features or toolchains share it, and a source that is a
    directory (e.g. a git repository) isn't copied but linked.
  */
  patchedCrateSrc =
    drv:
    let
      name = "${drv.crateName}-${drv.version}-src";
      isSet =
        attr:
        !(builtins.elem (drv.${attr} or null) [
          null
          ""
          [ ]
        ]);
      isChanged = lib.any isSet [
        "preUnpack"
        "postUnpack"
        "unpackPhase"
        "unpackCmd"
        "sourceRoot"
        "setSourceRoot"
        "srcs"
        "prePatch"
        "patches"
        "postPatch"
        "patchPhase"
      ];
    in
    if isChanged && drv ? overrideAttrs then
      withoutCrateDependencies drv {
        inherit name;
        configurePhase = ":";
        buildPhase = ":";
        installPhase = ''cp -r . "$out"'';
      }
    else
      pkgs.buildPackages.stdenvNoCC.mkDerivation {
        inherit name;
        inherit (drv) src;
        preferLocalBuild = true;
        buildCommand = ''
          if [ -d "$src" ]; then
            ln -s "$src" "$out"
          else
            unpackPhase
            mv "$sourceRoot" "$out"
          fi
        '';
      };

  /*
    The results of the build script of the crate `drv` (a crate derivation),
    in the layout of its `lib` output: `lib/<crate>.out` (`OUT_DIR`) and
    `lib/<crate>.opt` (what it printed), and `lib/<crate>.dir`, the
    directory of the crate in the build. The crate itself isn't compiled.

    Of its normal dependencies, only those with `links` are built, whose
    variables (`DEP_<LINKS>_*`) the build script may read: so one broken
    crate of the workspace doesn't affect those that depend on it.
  */
  buildScriptResults =
    drv:
    if drv ? override && drv ? overrideAttrs then
      withoutCrateDependencies
        (drv.override {
          dependencies = builtins.filter (dep: (dep.crateLinks or "") != "") (drv.completeDeps or [ ]);
        })
        (old: {
          name = "${old.name}-build-script";
          # With what the build script needs.
          inherit (old)
            dependencies
            completeDeps
            buildDependencies
            completeBuildDeps
            buildInputs
            completePropagatedBuildInputs
            ;
          buildPhase = ":";
          installPhase = ''
            mkdir -p $out/lib
            for i in out opt; do
              if [ -e "target/build/$crateName.$i" ]; then
                cp -r "target/build/$crateName.$i" $out/lib
              fi
            done
            pwd > "$out/lib/$crateName.dir"
          '';
        })
    else
      lib.getLib drv;

  # The crate derivation `drv` with one output, without its dependencies,
  # and with the attributes `attrs` (or a function of the old ones). For
  # derivations that don't compile the crate.
  withoutCrateDependencies =
    drv: attrs:
    drv.overrideAttrs (
      old:
      {
        outputs = [ "out" ];
        outputDev = [ "out" ];
        dependencies = [ ];
        completeDeps = [ ];
        buildDependencies = [ ];
        completeBuildDeps = [ ];
        buildInputs = [ ];
        completePropagatedBuildInputs = [ ];
        dontFixup = true;
      }
      // (if lib.isFunction attrs then attrs old else attrs)
    );

  /*
    The toolchain that the crates are built with, for `rustProjectJson`:
    `{ crate; inputs; librarySrc; }`, `inputs` the packages with `rustc` and
    `cargo`, and `librarySrc` the source of the standard library for a
    `rustc` of nixpkgs, which doesn't contain it, otherwise null. Read from
    `crate`, a crate with a name that has no crate override.
  */
  rustProjectToolchain =
    let
      crate = buildRustCrateForPkgs pkgs {
        crateName = "crate2nix-rust-project";
        version = "0.0.0";
        src = null;
        sha256 = "";
      };
      inputs = builtins.filter (input: (input.pname or null) != "jq" && !(input ? bintools)) (
        crate.nativeBuildInputs or [ ]
      );
      # The wrapper of nixpkgs, `<target>-rustc` when cross-compiling.
      rustc = lib.findFirst (
        input: lib.hasSuffix "rustc" (input.pname or "") && input ? unwrapped && input ? src
      ) null inputs;
    in
    {
      inherit crate inputs;
      librarySrc =
        if rustc != null then
          (pkgs.buildPackages.makeRustPlatform {
            inherit rustc;
            cargo = pkgs.buildPackages.cargo;
          }).rustLibSrc
        else
          null;
    };

  # The options `rustProject` of crate2nixConfig.
  rustProjectOptions =
    if usesCrate2nixConfig then
      builtins.seq crate2nixConfigResolved.validated crate2nixConfigResolved.config.rustProject
    else
      {
        check = "cargo";
        sysrootSrc = null;
      };

  /*
    The `rust-project.json` of the workspace for rust-analyzer, see
    `rustProjectCrates`. The results of the build scripts are only known
    after the build, so the derivation adds them, rather than the evaluation:
    no import from derivation.
  */
  rustProjectJsonFor =
    { localCratesSrc }:
    let
      project = rustProjectCrates { inherit localCratesSrc; };
      inherit (rustProjectOptions) check sysrootSrc;
      toolchain = rustProjectToolchain;
      optional = value: if value == null then "" else "${value}";
      # The arguments of cargo after the subcommand.
      targetArgs = lib.optionals isCrossCompiling [
        "--target"
        stdenv.hostPlatform.rust.rustcTargetSpec
      ];
      runnables = lib.optionals (check == "cargo") (
        [
          {
            kind = "flycheck";
            args = [
              "check"
              "-p"
              "{label}"
              "--all-targets"
              "--keep-going"
              "--message-format=json"
            ]
            ++ targetArgs;
          }
        ]
        # They would run on this machine.
        ++ lib.optionals (!isCrossCompiling) [
          {
            kind = "run";
            args = [
              "run"
              "-p"
              "{label}"
            ];
          }
          {
            kind = "testOne";
            args = [
              "test"
              "-p"
              "{label}"
              "--"
              "{test_id}"
              "--exact"
              "--show-output"
            ];
          }
        ]
      );
      input = pkgs.buildPackages.writeText "rust-project-input.json" (
        builtins.toJSON {
          inherit (project) crates;
          inherit runnables;
        }
      );
      addFacts = lib.concatStrings (
        lib.mapAttrsToList (
          packageId: facts:
          "addFacts "
          + lib.escapeShellArgs [
            packageId
            facts.crateName
            facts.dir
            (optional (facts.src or null))
            # Null if the crate has to be searched for.
            (if facts ? member && facts.member == null then "" else facts.member or ".")
            (optional facts.buildScript)
            (optional facts.procMacro)
            (toString facts.rustcOpts)
          ]
          + "\n"
        ) project.facts
      );
    in
    pkgs.buildPackages.runCommand "rust-project.json"
      {
        nativeBuildInputs = toolchain.inputs ++ [ pkgs.buildPackages.jq ];
        preferLocalBuild = true;
        passthru = { inherit project; };
      }
      ''
        rustc=$(type -P rustc)
        sysroot=$(rustc --print sysroot)

        # The source of the standard library. The one of the toolchain can
        # consist of links: rust-analyzer gets the directory they lead to.
        sysroot_src=${lib.escapeShellArg (optional sysrootSrc)}
        if [ -n "$sysroot_src" ]; then
          if [ ! -e "$sysroot_src/core/src/lib.rs" ]; then
            echo "error: rustProject.sysrootSrc of crate2nixConfig, $sysroot_src, isn't the source of the standard library:" >&2
            echo "  it has no core/src/lib.rs. It must be the directory \`lib/rustlib/src/rust/library\` of rust-src." >&2
            exit 1
          fi
        else
          sysroot_src=${lib.escapeShellArg (optional toolchain.librarySrc)}
          # In a toolchain that consists of links to its components, the
          # sysroot can be only the component with rustc.
          for directory in "$(dirname "$rustc")/.." "$sysroot"; do
            library=$directory/lib/rustlib/src/rust/library
            if [ -e "$library/core/src/lib.rs" ]; then
              real=$(realpath "$library/core/src/lib.rs")
              real=''${real%/core/src/lib.rs}
              if [ -e "$real/std/src/lib.rs" ]; then
                sysroot_src=$real
              else
                sysroot_src=$(realpath "$library")
              fi
            fi
          done
        fi
        if [ -z "$sysroot_src" ]; then
          echo "warning: the Rust toolchain has no source of the standard library, so rust-analyzer won't know \`std\`." >&2
          echo "  Add the component \`rust-src\` to the toolchain, or set \`rustProject.sysrootSrc\` in crate2nixConfig." >&2
        fi
        if [ ! -e "$sysroot/libexec/rust-analyzer-proc-macro-srv" ]; then
          echo "warning: the Rust toolchain has no \`rust-analyzer-proc-macro-srv\`: rust-analyzer may not expand proc-macros." >&2
        fi

        # Lines of `<package id> <kind> <value>`, separated by tabs.
        facts=$NIX_BUILD_TOP/facts
        touch "$facts"

        # The directory of the crate $2 in $1 with its Cargo.toml.
        searchCrate() {
          local manifest
          while IFS= read -r manifest; do
            if sed -n '/^\[package\]/,/^\[[^p]/p' "$manifest" \
              | grep -qE "^name[[:space:]]*=[[:space:]]*[\"']$2[\"']"; then
              dirname "$manifest"
              return
            fi
          done < <(find "$1/" -name Cargo.toml | sort)
          echo "error: no Cargo.toml of the crate $2 in $1" >&2
          return 1
        }

        # For both sides of a sed `s#…#…#`.
        sedQuote() { printf '%s' "$1" | sed 's/[][\\.*^$#&]/\\&/g'; }

        addFacts() {
          local id=$1 name=$2 dir=$3 src=$4 member=$5 script=$6 procMacro=$7 rustcOpts=$8 line
          fact() { printf '%s\t%s\t%s\n' "$id" "$1" "$2" >> "$facts"; }

          if [ -n "$src" ]; then
            dir=$(realpath "$src")
            if [ -z "$member" ]; then
              dir=$(searchCrate "$dir" "$name")
            elif [ "$member" != . ]; then
              dir=$(realpath "$dir/$member")
            fi
            fact dir "$dir"
          fi

          if [ -n "$procMacro" ]; then
            local dylib
            dylib=$(find "$procMacro/lib" -maxdepth 1 -type f \( -name '*.so' -o -name '*.dylib' \) | head -n 1)
            if [ -z "$dylib" ]; then
              echo "error: no library of the proc-macro $name in $procMacro/lib" >&2
              exit 1
            fi
            fact dylib "$dylib"
          fi

          # `--cfg` in the flags for rustc, which are shell code for
          # buildRustCrate.
          if [ -n "$rustcOpts" ]; then
            eval "set -- $rustcOpts"
            while [ $# -gt 0 ]; do
              case $1 in
                --cfg) fact cfg "$2"; shift ;;
                --cfg=*) fact cfg "''${1#--cfg=}" ;;
              esac
              shift
            done
          fi

          # An override can turn the build script off: then there is no `.opt`.
          if [ -n "$script" ] && [ -e "$script/lib/$name.opt" ]; then
            local out=$script/lib/$name.out buildDir=/none
            fact env "OUT_DIR=$out"
            fact out "$out"
            if [ -e "$script/lib/$name.dir" ]; then
              buildDir=$(cat "$script/lib/$name.dir")
            fi
            # Paths in the build directory: of OUT_DIR, and of the source.
            sed -n \
              -e "s#[^[:space:]\"'=:]*/target/build/$name\.out#$out#g" \
              -e "s#$(sedQuote "$buildDir")\([/\"':[:space:]]\|\$\)#$(sedQuote "$dir")\1#g" \
              -e 's/^cargo::\{0,1\}rustc-\(cfg\|env\)=/\1\t/p' \
              "$script/lib/$name.opt" \
              | while IFS= read -r line || [ -n "$line" ]; do
                printf '%s\t%s\n' "$id" "$line"
              done >> "$facts"
          fi
        }
        ${addFacts}
        jq --rawfile facts "$facts" \
          --arg sysroot "$sysroot" \
          --arg sysroot_src "$sysroot_src" \
          --arg env "$(type -P env)" \
          --arg rustc "$rustc" \
          --arg rustdoc "$(type -P rustdoc || true)" \
          --arg cargo "$(type -P cargo || echo cargo)" \
          '
          # The facts by package id and kind, as lists.
          (reduce ($facts | split("\n")[] | select(. != "") | split("\t")) as $f ({ };
            .[$f[0]][$f[1]] += [$f[2:] | join("\t")])) as $facts
          | {
            sysroot: $sysroot,
            sysroot_src: (if $sysroot_src == "" then null else $sysroot_src end),
            crates: [.crates[] | ($facts[.packageId] // { }) as $f | .isBuildScript as $isBuildScript
              | del(.packageId, .isBuildScript)
              | if $f.dir then
                  walk(if type == "string" and startswith("${rustProjectSrc}")
                    then $f.dir[0] + ltrimstr("${rustProjectSrc}") else . end)
                else . end
              | if .is_proc_macro then .proc_macro_dylib_path = $f.dylib[0] else . end
              | if $isBuildScript then . else
                  # rust-analyzer only reads `name` and `key="value"`.
                  .cfg += ([($f.cfg // [ ])[] | sub("\\s*=\\s*\""; "=\"")
                    | select(test("^[A-Za-z_][A-Za-z0-9_]*(=\".*\")?$"))] - .cfg | unique)
                  | .env += ([($f.env // [ ])[] | capture("^(?<key>[^=]*)=(?<value>.*)$")] | from_entries)
                  | .source.include_dirs += ($f.out // [ ])
                end],
            runnables: [.runnables[] | {
              program: $env,
              args: (["RUSTC=" + $rustc]
                + (if $rustdoc == "" then [ ] else ["RUSTDOC=" + $rustdoc] end)
                + [$cargo] + .args),
              cwd: ".",
              kind
            }]
          }' ${input} > $out
      '';

  /*
    JSON-compatible metadata, with functions omitted and paths/derivations
    represented by their paths, without adding build dependencies to an export.
  */
  jsonCrateData =
    value:
    if builtins.isString value || builtins.isPath value then
      builtins.unsafeDiscardStringContext (toString value)
    else if builtins.isAttrs value then
      if lib.isDerivation value || value ? __toString || value ? outPath then
        builtins.unsafeDiscardStringContext (toString value)
      else
        lib.mapAttrs (_: jsonCrateData) (lib.filterAttrs (_: v: !lib.isFunction v) value)
    else if builtins.isList value then
      map jsonCrateData (builtins.filter (v: !lib.isFunction v) value)
    else
      value;

  /*
    The dependencies of the crate `packageId` that are enabled for `features`,
    as `{ dependencies; buildDependencies; }` lists of dependency configs.

    Normal dependencies are filtered for `graph.target` and build
    dependencies for `graph.build.target`, where `graph` is the crate graph
    the crate is built in. With `withDevDependencies`, the crate's
    dev-dependencies are appended to its normal dependencies (crate2nix does
    this for the root crate when building tests).
  */
  enabledCrateDependencies =
    {
      crateConfigs,
      packageId,
      features,
      graph,
      withDevDependencies,
    }:
    let
      crateConfig = crateConfigs.${packageId};
    in
    {
      dependencies = filterEnabledDependencies {
        inherit features;
        inherit (graph) target;
        featureMap = crateConfig.features or { };
        dependencies =
          (crateConfig.dependencies or [ ])
          ++ lib.optionals withDevDependencies (crateConfig.devDependencies or [ ]);
      };
      buildDependencies = filterEnabledDependencies {
        inherit features;
        inherit (graph.build) target;
        featureMap = crateConfig.features or { };
        dependencies = crateConfig.buildDependencies or [ ];
      };
    };

  # Whether `dependency` is a proc_macro crate, which must be compiled for the
  # build architecture, i.e. taken from the build-time crate graph.
  isProcMacroDependency =
    crateConfigs: dependency: crateConfigs.${dependency.packageId}.procMacro or false;

  # Whether the crates are built for another platform than the one they are
  # built on.
  isCrossCompiling = stdenv.buildPlatform.config != stdenv.hostPlatform.config;

  # Whether there are `crate2nixConfig` modules: without, it is never
  # evaluated.
  usesCrate2nixConfig = crate2nixConfigUsed;

  /*
    The `crate2nixConfig` modules, evaluated once for the package set of the
    target and, when cross-compiling, once for that of the build platform
    (the `pkgs` module argument), and resolved for the crates of Cargo.nix.
    See `crate2nixConfigLib.resolve`.
  */
  crate2nixConfigResolved =
    let
      evaluate =
        pkgs:
        crate2nixConfigLib.evaluate {
          modules = crate2nixConfigModules;
          inherit pkgs;
        };
      target =
        if crate2nixConfigTargetEvaluation != null then crate2nixConfigTargetEvaluation else evaluate pkgs;
    in
    crate2nixConfigLib.resolve {
      evaluations = {
        inherit target;
        build = if isCrossCompiling then evaluate pkgs.buildPackages else target;
      };
      inherit crates;
      isCross = isCrossCompiling;
      # (Without members, there is nothing to compare the config with.)
      memberTargets =
        if workspaceMemberIds == [ ] then
          null
        else
          lib.genAttrs workspaceMemberIds (packageId: recordedTestTargets crates.${packageId});
      hasCrateOverride = packageId: defaultCrateOverrides ? ${crates.${packageId}.crateName};
    };

  # Whether crate2nixConfig has settings only for the crates built for the
  # build platform (`buildPlatform`) or only for the others
  # (`targetPlatform`), so that the two need derivations of their own, also
  # when compiling natively.
  crate2nixConfigSplitsRoles = usesCrate2nixConfig && crate2nixConfigResolved.hasRoleSettings;

  /*
    Applies `crate2nixConfig` to the `buildRustCrate` arguments `attrs` of
    the crate `packageId`, see `crate2nixConfigLib.resolve`.
  */
  applyCrate2nixConfig =
    {
      packageId,
      forBuildPlatform,
      forTests,
      forTargets ? null,
      usesBuildPackages,
      listsAsArguments ? [ ],
    }:
    attrs:
    if usesCrate2nixConfig then
      crate2nixConfigResolved.apply (
        {
          inherit
            packageId
            forBuildPlatform
            forTests
            usesBuildPackages
            listsAsArguments
            ;
        }
        # Only for the examples and benchmarks, see `buildCrateDerivation`.
        // lib.optionalAttrs (forTargets != null) { inherit forTargets; }
      ) attrs
    else
      attrs;

  /*
    The `dotCargoConfig` option of crate2nixConfig, resolved: the settings of
    `.cargo/config.toml` that apply, see `dotCargoConfigLib.resolve`. Its
    warnings are printed when a crate is built or the profiles are resolved.
  */
  dotCargoConfigResolved =
    let
      resolved = dotCargoConfigLib.resolve {
        inherit dotCargoConfig;
        dirs = dotCargoConfigDirs;
        appliesProfiles = true;
      };
    in
    dotCargoConfigLib.withWarnings resolved.warnings resolved;

  /*
    The rustflags from `.cargo/config.toml` for crates built for the host
    platform, escaped for `buildRustCrate`. `cfg(...)` keys are evaluated
    for `makeDefaultTarget stdenv.hostPlatform`, like the `cfg(...)` of
    dependencies.
  */
  dotCargoConfigRustflags =
    let
      target = makeDefaultTarget stdenv.hostPlatform;
    in
    map dotCargoConfigLib.escapeRustflag (
      dotCargoConfigLib.rustflags {
        inherit (dotCargoConfigResolved) settings;
        triple = target.name;
        matchesCfg =
          key: dotCargoConfigLib.evalCfg { inherit target targetFeatures; } (dotCargoConfigLib.parseCfg key);
      }
    );

  /*
    The rustdocflags from `.cargo/config.toml` for crates built for the host
    platform, for their docs and documentation tests: like cargo with
    `--target`, not for those built for the build platform when
    cross-compiling. Passed as arguments, not through buildRustCrate's
    shell scripts.
  */
  dotCargoConfigRustdocflags = (dotCargoConfigLib.rustdocflags or (_: [ ])) {
    inherit (dotCargoConfigResolved) settings;
    triple = (makeDefaultTarget stdenv.hostPlatform).name;
  };

  /*
    The `buildRustCrate` attributes from `.cargo/config.toml` for a crate
    built with `cratePkgs`.

    Like cargo with `--target`, the rustflags only apply to the crates built
    for the host platform when cross-compiling, not to build scripts and the
    crates built for the build platform (proc-macros, build dependencies).
    Without cross-compilation, they apply to all of them, as with a plain
    `cargo build`.
  */
  dotCargoConfigCrateAttrs =
    cratePkgs:
    let
      isNative = stdenv.buildPlatform.config == stdenv.hostPlatform.config;
      forHostPlatform = cratePkgs.stdenv.hostPlatform.config == stdenv.hostPlatform.config;
    in
    {
      extraRustcOpts = lib.optionals forHostPlatform dotCargoConfigRustflags;
      extraRustcOptsForBuildRs = lib.optionals isNative dotCargoConfigRustflags;
    };

  /*
    A setup hook that sets the variables of the `[env]` table of
    `.cargo/config.toml` before the crate is configured (and its build
    script runs), as a list for `nativeBuildInputs`: empty without
    variables.
  */
  dotCargoConfigEnvHooks =
    cratePkgs:
    let
      inherit (dotCargoConfigResolved.env) vars;
    in
    lib.optional (vars != { }) (
      cratePkgs.buildPackages.makeSetupHook { name = "crate2nix-cargo-config-env-hook"; } (
        cratePkgs.buildPackages.writeText "crate2nix-cargo-config-env-hook.sh" (
          dotCargoConfigLib.envHookScript vars
        )
      )
    );

  /*
    Environment variables that cargo sets when compiling a crate but
    `buildRustCrate` does not, as crate attributes. `buildRustCrate` hands
    them on to the derivation as environment variables, and the crate config
    (and crate overrides) can override them.

    - `CARGO_CRATE_NAME`: the name of the crate being compiled, with `-`
      replaced by `_`. cargo sets it per target (the library, each binary,
      each test, `build_script_build` for the build script), and so does
      crate2nix's `buildRustCrate`, which takes the library's name for the
      default and keeps any other value for all targets. nixpkgs' compiles
      all targets with the value given here, the library's name: right for
      the library, its tests and binaries named like the library (the default
      binary of a package), wrong for other binaries, integration tests and
      the build script.

    `CARGO` is set by `cargoEnvHook` instead.
  */
  cargoEnvVars = crateConfig: {
    CARGO_CRATE_NAME = lib.replaceStrings [ "-" ] [ "_" ] (
      crateConfig.libName or crateConfig.crateName
    );
  };

  /*
    A setup hook that sets `CARGO`, the path of the cargo binary, which build
    scripts and proc-macros such as sqlx's and proc-macro-crate's run, before
    the crate is configured.

    It takes the `cargo` that `buildRustCrate` puts on the `PATH`: its `cargo`
    argument (e.g. from a Rust toolchain overlay), or the crate's `cargo`
    attribute. A `CARGO` that is already set, e.g. by a crate override, wins.
  */
  cargoEnvHook =
    pkgs:
    pkgs.buildPackages.makeSetupHook { name = "crate2nix-cargo-env-hook"; } (
      pkgs.buildPackages.writeText "crate2nix-cargo-env-hook.sh" ''
        crate2nixSetCargo() {
          if [ -z "''${CARGO:-}" ]; then
            CARGO="$(command -v cargo || true)"
            export CARGO
          fi
        }
        preConfigureHooks+=(crate2nixSetCargo)
      ''
    );

  /*
    The package metadata of `crateConfig` (only there with
    `crate2nix generate --crate-metadata`), escaped for `buildRustCrate`.

    `buildRustCrate` pastes these values into its configure script as
    `export CARGO_PKG_DESCRIPTION="<value>"` etc. without escaping them, so
    e.g. backticks in a description would run a command. Escaping the
    characters that are special in double quotes makes the variables hold the
    values from `Cargo.toml`. The crate configs keep the unescaped values,
    but crate overrides get (and must set) escaped ones.
  */
  escapedPackageMetadata =
    crateConfig:
    lib.mapAttrs
      (
        _name:
        lib.escape [
          "\\"
          "\""
          "$"
          "`"
        ]
      )
      (
        lib.filterAttrs (
          name: _value:
          builtins.elem name [
            "description"
            "license"
            "repository"
            "homepage"
          ]
        ) crateConfig
      );

  /*
    What `buildCrateDerivation` needs of the package set `pkgs` that is the
    same for all of its crates: `{ pkgs; buildRustCrate; envHooks;
    fromCargoConfig; }`. The crate graphs compute it once per package set,
    not once per crate: `buildRustCrateForPkgsFunc pkgs` instantiates
    crate2nix's `buildRustCrate` anew with each call (`pkgs.buildRustCrate`
    is only looked up), and the hooks are derivations. That saves a good
    part of the evaluation time of large crate graphs, and the derivations
    stay the same.
  */
  cratePkgsContext = buildRustCrateForPkgsFunc: pkgs: {
    inherit pkgs;
    buildRustCrate = searchCrateInBuilderOverriddenSrc (buildRustCrateForPkgsFunc pkgs);
    # The setup hooks for `nativeBuildInputs` that all crates get.
    envHooks = [ (cargoEnvHook pkgs) ] ++ dotCargoConfigEnvHooks pkgs;
    fromCargoConfig = dotCargoConfigCrateAttrs pkgs;
  };

  /*
    Calls `buildRustCrateForPkgsFunc pkgs` for the crate `packageId`, as
    `context.buildRustCrate`, where `context` is the `cratePkgsContext` of
    `pkgs`.

    This is the one place that turns a crate config into a `buildRustCrate`
    call. `builtRustCratesWithFeatures` and `builtRustCratesForRoots` both
    use it and differ only in how they look up the derivations of
    dependencies: `dependencyDerivation forBuild dependency` returns the
    derivation of the dependency config `dependency` in the build-time crate
    graph (`forBuild = true`, for build dependencies and proc-macros) or in
    the host graph.

    `enabled` is `enabledCrateDependencies` for this crate and `features`.
    `profile`, `forHost` and `isTestRoot` select the profile flags, see
    `crateCargoProfileAttrs`.

    `targets`, for a workspace member with `isTestRoot`, builds its
    examples or benchmarks instead (see `memberTargetsBuild`): `{ kind;
    selected; }`, where `kind` is "example" or "bench" and `selected` the
    targets for buildRustCrate.
  */
  buildCrateDerivation =
    {
      crateConfigs,
      context,
      packageId,
      features,
      enabled,
      dependencyDerivation,
      profile,
      forHost,
      isTestRoot,
      targets ? null,
      # Return the arguments for `buildRustCrate` instead: `{ attrs;
      # configuredAttrs; }`, without crate2nixConfig, and with it but without
      # its lists that are passed as arguments (`argumentListsFor`).
      attrsOnly ? false,
    }:
    let
      inherit (context) pkgs;
      crateConfig' = crateConfigs."${packageId}";
      crateConfig = builtins.removeAttrs crateConfig' [
        "resolvedDefaultFeatures"
        "devDependencies"
        "localCrate"
        # Moved into `localCrate` by `cargoNix`, never an attribute of the
        # crate for buildRustCrate.
        "nestedCrates"
        # Only for `runTests`, see crateWithTest.
        "libDoctest"
        # Only for the docs, see `docCrates`.
        "libDoc"
        # The `[lints]` of Cargo.toml, applied by crate2nixConfig's
        # `lints = "cargo"` only.
        "cargoLints"
        # The integration tests, as `cargo metadata` lists them.
        "testTargets"
        # The root files of all targets, for crate2nixConfig's `fmt` check.
        "sourceRoots"
        # Whether the crate has a library and the names of its integration
        # tests, for crate2nixConfig's `checks.testTargets`.
        "hasLib"
        "integrationTestNames"
        # Whether the crate has a build script, for `rustProjectJson`.
        "hasBuildScript"
        # The examples and benchmarks, see `targets`.
        "examples"
        "benches"
      ];
      dependencies = map (
        dependency:
        if isProcMacroDependency crateConfigs dependency then
          dependencyDerivation true dependency
        else
          dependencyDerivation false dependency
      ) enabled.dependencies;
      buildDependencies = map (
        dependency: dependencyDerivation true dependency
      ) enabled.buildDependencies;
      # Order (build dependencies, then normal dependencies) feeds the
      # crateRenames grouping below.
      dependenciesWithRenames = lib.filter (d: d ? "rename") (
        enabled.buildDependencies ++ enabled.dependencies
      );
      # Crate renames have the form:
      #
      # {
      #    crate_name = [
      #       { version = "1.2.3"; rename = "crate_name01"; }
      #    ];
      #    # ...
      # }
      crateRenames =
        let
          grouped = lib.groupBy (dependency: dependency.name) dependenciesWithRenames;
          versionAndRename =
            dep:
            let
              package = crateConfigs."${dep.packageId}";
            in
            {
              inherit (dep) rename;
              inherit (package) version;
            };
        in
        lib.mapAttrs (name: builtins.map versionAndRename) grouped;
      # On Darwin, rustc gives dynamic libraries a relative install
      # name (target/lib/lib<name>-<hash>.dylib) and buildRustCrate does
      # not fix it, so binaries linked against them fail to load them.
      # fixDarwinDylibNames rewrites the install name to the store path.
      # It is passed as buildRustCrate's nativeBuildInputs argument, not
      # as a crate attribute, so that crate overrides which set
      # nativeBuildInputs cannot drop it.
      # https://github.com/nix-community/crate2nix/issues/116
      # cargoEnvHook is passed the same way.
      buildsDynamicLibrary = lib.any (crateType: crateType == "cdylib" || crateType == "dylib") (
        crateConfig.type or [ ]
      );
      extraNativeBuildInputs =
        context.envHooks
        ++ lib.optional (
          pkgs.stdenv.hostPlatform.isDarwin && buildsDynamicLibrary
        ) pkgs.buildPackages.fixDarwinDylibNames;
      profileAttrs = crateCargoProfileAttrs {
        inherit
          profile
          forHost
          packageId
          crateConfig
          isTestRoot
          ;
      };
      inherit (context) fromCargoConfig;
      extraRustcOptsForBuildRs =
        profileAttrs.extraRustcOptsForBuildRs ++ fromCargoConfig.extraRustcOptsForBuildRs;
      configArgs = {
        inherit packageId;
        forBuildPlatform = forHost;
        # Test graphs, and only they, unwind (see `graphCargoProfile`),
        # unless the profile says otherwise (`targetsCargoProfile`).
        forTests = profile.forTests or (profile.unwind or false);
        usesBuildPackages = forHost && isCrossCompiling;
      }
      // lib.optionalAttrs (targets != null) {
        forTargets = targets.kind;
      };
      crateAttrs = (
        cargoEnvVars crateConfig
        # Cargo.nix leaves out `libName` if it is the crate name with `-`
        # replaced by `_` (and has it for a crate without a library). Pass
        # it anyway: `buildRustCrate` defaults to the crate name as it is and
        # puts the name into the derivation, so leaving it out would change
        # the derivations of the crates with a `-` in their names.
        // {
          libName = lib.replaceStrings [ "-" ] [ "_" ] crateConfig.crateName;
        }
        // crateConfig
        // escapedPackageMetadata crateConfig
        // {
          src =
            if localCratesFileset != null && crateConfig' ? localCrate then
              filesetLocalCrateSrc {
                crateConfig = crateConfig';
                inherit packageId features;
              }
            else
              crateConfig.src or (fetchurl rec {
                name = "${crateConfig.crateName}-${crateConfig.version}.tar.gz";
                # https://www.pietroalbini.org/blog/downloading-crates-io/
                # Not rate-limited, CDN URL.
                url = "https://static.crates.io/crates/${crateConfig.crateName}/${crateConfig.crateName}-${crateConfig.version}.crate";
                sha256 =
                  assert (lib.assertMsg (crateConfig ? sha256) "Missing sha256 for ${name}");
                  crateConfig.sha256;
              });
          # The profile's flags come first, then the rustflags from
          # .cargo/config.toml (as cargo passes them after the profile's), so
          # that flags of the crate config and of crate overrides that append
          # to them win.
          extraRustcOpts =
            profileAttrs.extraRustcOpts
            ++ fromCargoConfig.extraRustcOpts
            ++
              lib.lists.optional (targetFeatures != [ ])
                "-C target-feature=${lib.concatMapStringsSep "," (x: "+${x}") targetFeatures}";
          inherit (profileAttrs) release;
          inherit
            features
            dependencies
            buildDependencies
            crateRenames
            ;
        }
        # Unless the profile leaves it to buildRustCrate.
        // builtins.intersectAttrs { codegenUnits = null; } profileAttrs
        # Only if there are any, so that the derivations are the same as
        # without profile support when profiles don't apply.
        // lib.optionalAttrs (extraRustcOptsForBuildRs != [ ]) { inherit extraRustcOptsForBuildRs; }
        # The examples or the benchmarks of crate2nix's buildRustCrate.
        // lib.optionalAttrs (targets != null) (
          if targets.kind == "example" then
            {
              buildTargets = [ "examples" ];
              crateExamples = targets.selected;
            }
          else
            {
              buildTargets = [ "benches" ];
              crateBenches = targets.selected;
            }
        )
      );
      # crate2nixConfig's lists that are arguments of buildRustCrate, passed
      # as arguments with `extraNativeBuildInputs`, so that crate overrides
      # (which change the crate's attributes) don't replace them. They come
      # before other arguments, e.g. those of the `clippy` check.
      # A proc macro keeps `extraRustcOpts` as an attribute, so that an
      # `extraRustcOptsForProcMacro` of the crate (or of a crate override)
      # still replaces it.
      argumentLists =
        if usesCrate2nixConfig then
          removeAttrs (crate2nixConfigResolved.argumentListsFor configArgs) (
            lib.optional (crateAttrs.procMacro or false) "extraRustcOpts"
          )
        else
          { };
      drv = context.buildRustCrate (
        applyCrate2nixConfig (
          configArgs // { listsAsArguments = builtins.attrNames argumentLists; }
        ) crateAttrs
      );
    in
    if attrsOnly then
      {
        attrs = crateAttrs;
        configuredAttrs = applyCrate2nixConfig (
          configArgs // { listsAsArguments = builtins.attrNames argumentLists; }
        ) crateAttrs;
      }
    else if drv ? override then
      drv.override (
        args:
        lib.mapAttrs (name: list: list ++ (args.${name} or [ ])) argumentLists
        // {
          nativeBuildInputs =
            (argumentLists.nativeBuildInputs or [ ])
            ++ (args.nativeBuildInputs or [ ])
            ++ extraNativeBuildInputs;
        }
      )
    # A buildRustCrate without `override`: the lists as attributes.
    else if argumentLists != { } then
      context.buildRustCrate (applyCrate2nixConfig configArgs crateAttrs)
    else
      drv;

  # Returns the actual derivations for the given dependencies.
  dependencyDerivations =
    {
      buildByPackageId,
      features,
      dependencies,
      target,
    }:
    assert (builtins.isList features);
    assert (builtins.isList dependencies);
    assert (builtins.isAttrs target);
    let
      enabledDependencies = filterEnabledDependencies {
        inherit dependencies features target;
      };
      depDerivation = dependency: buildByPackageId dependency.packageId;
    in
    map depDerivation enabledDependencies;

  /*
    Returns a sanitized version of val with all values substituted that cannot
    be serialized as JSON.
  */
  sanitizeForJson =
    val:
    if builtins.isAttrs val then
      lib.mapAttrs (n: sanitizeForJson) val
    else if builtins.isList val then
      builtins.map sanitizeForJson val
    else if builtins.isFunction val then
      "function"
    else
      val;

  # Returns various tools to debug a crate.
  debugCrate =
    {
      packageId,
      target ? makeDefaultTarget stdenv.hostPlatform,
      hostTarget ? makeDefaultTarget stdenv.buildPlatform,
    }:
    assert (builtins.isString packageId);
    let
      debug = rec {
        # The built tree as passed to buildRustCrate.
        buildTree = buildRustCrateWithFeatures {
          buildRustCrateForPkgsFunc = _: lib.id;
          inherit packageId;
        };
        sanitizedBuildTree = sanitizeForJson buildTree;
        dependencyTree = sanitizeForJson (buildRustCrateWithFeatures {
          buildRustCrateForPkgsFunc = _: crate: {
            "01_crateName" = crate.crateName or false;
            "02_features" = crate.features or [ ];
            "03_dependencies" = crate.dependencies or [ ];
          };
          inherit packageId;
        });
        # `{ target; host; }` with resolver "2" or later, otherwise the
        # features of each crate as before.
        mergedPackageFeatures =
          let
            byKind =
              if featureUnification == "metadata" then
                metadataMergedFeatures crates
              else if featureUnification == "workspace" then
                mergeWorkspaceFeaturesByKind { inherit packageId target hostTarget; }
              else
                mergePackageFeaturesByKind {
                  features = rootFeatures;
                  inherit packageId target hostTarget;
                };
          in
          if splitHostFeatures then byKind else byKind.target;
        diffedDefaultPackageFeatures = diffDefaultPackageFeatures {
          inherit packageId target;
        };
      };
    in
    {
      internal = debug;
    };

  /*
    Returns differences between the features that cargo resolved when
    `Cargo.nix` was generated (`resolvedDefaultFeatures`) and the features
    that crate2nix resolves for `packageId` with `features`, as JSON:

    * `onlyInCargo`: crates in `crateConfigs` (that cargo resolved) that
      crate2nix does not build for `packageId`, e.g. those of other workspace
      members, of other platforms or dev-dependencies.
    * `onlyInCrate2Nix`: crates that crate2nix builds but cargo did not
      resolve. Always empty, as feature resolution fails for crates missing
      from `crateConfigs`; kept for the shape of the output.
    * `differentFeatures`: `{ <packageId> = { cargo; crate2nix; }; }` for the
      crates whose features differ. Only feature names are compared:
      crate2nix's `dep:<name>` and `<dep>/<feature>` entries are left out, as
      cargo does not list them.

    This is useful for verifying the feature resolution in crate2nix. Some
    differences are expected:

    * Cargo resolves the features of the whole workspace together (like
      `featureUnification = "workspace"`), while this resolves the features
      for `packageId` alone, whatever `featureUnification` is.
    * Cargo resolves for all platforms, including dev-dependencies.
    * Cargo resolves with the features `crate2nix generate` was called with:
      by default all features (`--all-features`), so a root crate with
      non-default features differs unless `features` names them.
  */
  diffDefaultPackageFeatures =
    {
      crateConfigs ? crates,
      packageId,
      target,
      features ? rootFeatures,
    }:
    assert (builtins.isAttrs crateConfigs);
    let
      isFeatureName = feature: !(lib.hasPrefix "dep:" feature) && !(lib.hasInfix "/" feature);
      crate2nixFeatures = builtins.mapAttrs (_: builtins.filter isFeatureName) (mergePackageFeatures {
        inherit
          crateConfigs
          packageId
          target
          features
          ;
      });
      # Every crate in `crateConfigs` was resolved by cargo; those without
      # features have no `resolvedDefaultFeatures`.
      cargoFeaturesOf = packageId: crateConfigs.${packageId}.resolvedDefaultFeatures or [ ];
      sort = lib.sort (a: b: a < b);
      onlyInCargo = builtins.attrNames (
        builtins.removeAttrs crateConfigs (builtins.attrNames crate2nixFeatures)
      );
      onlyInCrate2Nix = [ ];
      differentFeatures = lib.filterAttrs (_: { cargo, crate2nix }: cargo != crate2nix) (
        builtins.mapAttrs (packageId: crateFeatures: {
          cargo = sort (cargoFeaturesOf packageId);
          crate2nix = sort crateFeatures;
        }) crate2nixFeatures
      );
    in
    builtins.toJSON {
      inherit onlyInCargo onlyInCrate2Nix differentFeatures;
    };

  /*
    Returns an attrset mapping packageId to the list of enabled features.

    If multiple paths to a dependency enable different features, the
    corresponding feature sets are merged. Features in rust are additive.
  */
  mergePackageFeatures = args: (mergePackageFeaturesByKind (args // { splitHost = false; })).target;

  /*
    Like `mergePackageFeatures`, but returns `{ target; host; }`: with
    `splitHost` (`splitHostFeatures` by default), the crates built for the
    build platform (build dependencies, proc-macros and everything they
    depend on) get their features resolved into `host`, separately from
    `target`, as cargo's feature resolver "2" does. Without, `host` is
    `target`.

    `hostTarget` is the platform the `host` crates are built for (by default
    `target`).
  */
  mergePackageFeaturesByKind =
    {
      splitHost ? splitHostFeatures,
      ...
    }@args:
    featuresByKind splitHost (mergeRootFeatures (args // { inherit splitHost; }));

  # The `{ target; host; }` feature lists of the feature sets that
  # `mergePackageFeaturesImpl` resolved.
  featuresByKind =
    splitHost: featureSets:
    let
      toLists = builtins.mapAttrs (_packageId: builtins.attrNames);
      target = toLists featureSets.target;
    in
    {
      inherit target;
      host = if splitHost then toLists featureSets.host else target;
    };

  /*
    Returns an attrset mapping packageId to the list of enabled features, like
    mergePackageFeatures, but resolved for all workspace members together, as
    cargo does with `resolver.feature-unification = "workspace"`.

    `packageId` (if it is not a member, it is added) is resolved with `features`,
    every other workspace member with `memberFeatures.<its id>` or
    `rootFeatures`. With `runTests`, the
    devDependencies of all of them are included, as `cargo test` at the
    workspace root does.
  */
  mergeWorkspaceFeatures =
    args: (mergeWorkspaceFeaturesByKind (args // { splitHost = false; })).target;

  # Like `mergeWorkspaceFeatures`, but returns `{ target; host; }`, see
  # `mergePackageFeaturesByKind`.
  mergeWorkspaceFeaturesByKind =
    {
      crateConfigs ? crates,
      packageId ? null,
      features ? rootFeatures,
      target,
      hostTarget ? target,
      splitHost ? splitHostFeatures,
      runTests ? false,
      memberIds ? workspaceMemberIds,
      # The features of members other than `packageId`, by package id, if
      # not `rootFeatures`.
      memberFeatures ? { },
    }:
    assert (builtins.isList memberIds);
    let
      rootPackageIds = lib.unique (memberIds ++ lib.optional (packageId != null) packageId);
      mergeRoot =
        featuresByPackageId: rootPackageId:
        mergeRootFeatures {
          inherit
            crateConfigs
            featuresByPackageId
            rootPackageId
            target
            hostTarget
            splitHost
            runTests
            ;
          packageId = rootPackageId;
          features =
            if rootPackageId == packageId then features else memberFeatures.${rootPackageId} or rootFeatures;
        };
      mergeRoots = featuresByPackageId: lib.foldl' mergeRoot featuresByPackageId rootPackageIds;
      # The dev-dependencies of a root are only resolved with the root itself,
      # so features that later roots enable for it, e.g. `dev_dependency/x`,
      # need another pass. Ends, since features are only added.
      mergeRootsUntilStable =
        featuresByPackageId:
        let
          merged = mergeRoots featuresByPackageId;
        in
        if merged == featuresByPackageId then merged else mergeRootsUntilStable merged;
    in
    featuresByKind splitHost (
      (if runTests then mergeRootsUntilStable else mergeRoots) {
        target = { };
        host = { };
      }
    );

  # mergeWorkspaceFeaturesByKind for the workspace members with rootFeatures
  # on the host platform, for normal builds and for test builds. Shared by the
  # builds of all workspace members with featureUnification = "workspace".
  workspaceMergedFeatures =
    let
      mergeFor =
        runTests:
        mergeWorkspaceFeaturesByKind {
          inherit runTests;
          target = makeDefaultTarget stdenv.hostPlatform // {
            test = runTests;
          };
          hostTarget = makeDefaultTarget stdenv.buildPlatform;
        };
    in
    if featureUnification == "metadata" then
      let
        features = checkMetadataFeatures rootFeatures (metadataMergedFeatures crates);
      in
      {
        build = features;
        test = features;
      }
    else
      {
        build = mergeFor false;
        test = mergeFor true;
      };

  /*
    The features of each crate as cargo resolved them when `Cargo.nix` was
    generated (`resolvedDefaultFeatures`), expanded through the crate's
    feature map so that its `dep:<name>` and `<name>/<feature>` entries
    enable optional dependencies, as `{ target; host; }` like
    `mergePackageFeaturesByKind` (`host` is `target`: `cargo metadata`
    does not split them). With featureUnification = "metadata", nothing is
    resolved at evaluation time: the features are the same for every root,
    platform and test build.
  */
  /*
    Returns `result` if `features`, the features asked for a root crate, are
    the default `[ "default" ]`, and throws otherwise: with
    featureUnification = "metadata", the features are those that
    `crate2nix generate` resolved.
  */
  checkMetadataFeatures =
    features: result:
    if features == [ "default" ] then
      result
    else
      throw (
        "crate2nix: with featureUnification = \"metadata\", every crate has the features that "
        + "`crate2nix generate` resolved"
        + (
          if cargoMetadataFeatureOptions == null then
            ""
          else if cargoMetadataFeatureOptions == [ ] then
            " (with the default features)"
          else
            " (with `${lib.concatStringsSep " " cargoMetadataFeatureOptions}`)"
        )
        + ", so the features of a root crate can't be chosen at evaluation time, but `rootFeatures` "
        + "or `features` is ${builtins.toJSON features}. Leave them at the default and generate "
        + "Cargo.nix with the features instead, e.g. `crate2nix generate --default-features "
        + "--features ...`, or use featureUnification = \"workspace\"."
      );

  metadataMergedFeatures =
    crateConfigs:
    let
      target = builtins.mapAttrs (
        _: crateConfig:
        expandFeatures (crateConfig.features or { }) (crateConfig.resolvedDefaultFeatures or [ ])
      ) crateConfigs;
    in
    {
      inherit target;
      host = target;
    };

  /*
    Drops a requested "default" feature if the crate does not declare one.

    Edges with default features on (`dependencyFeatures`) and the default
    `rootFeatures` request "default" whether or not the crate declares that
    feature. Cargo ignores such a request: it never sets
    `cfg(feature = "default")` for a crate without a `default` feature. If
    crate2nix kept it, the crate would be built with and without it,
    depending on how it is reached, as two derivations (with different
    `-C metadata`), and so would everything that depends on it.

    A declared but empty `default = []` is kept in the crate's `features`
    (see `Cargo.nix.tera`), so "default" stays as requested for it, as cargo
    does: crates like document-features check `cfg(feature = "default")`.
  */
  normalizeDefaultFeature =
    crateConfig: features:
    if (crateConfig.features or { }) ? default then
      features
    else
      builtins.filter (feature: feature != "default") features;

  /*
    `mergePackageFeaturesImpl` for a root crate. It is resolved with `features`
    and with those that the roots resolved before it (in `featuresByPackageId`)
    enable for it: together, they can enable more than each on its own, e.g.
    `dep?/feature` if only another root enables `dep`.

    With `splitHost`, a root crate that is a proc-macro is resolved into both
    `target` and `host`: it is built for the build platform (see
    `rootGraphOf`), but like with cargo, the features that it enables also count
    for the crates of the target, e.g. with featureUnification = "workspace".
  */
  mergeRootFeatures =
    {
      crateConfigs ? crates,
      packageId,
      features ? rootFeatures,
      featuresByPackageId ? {
        target = { };
        host = { };
      },
      splitHost ? false,
      ...
    }@args:
    let
      resolveInto =
        kind: cache:
        mergePackageFeaturesImpl (
          args
          // {
            featuresByPackageId = cache;
            forHost = kind == "host";
            features = builtins.attrNames ((cache.${kind}.${packageId} or { }) // listToSet features);
          }
        );
      resolved = resolveInto "target" featuresByPackageId;
    in
    if splitHost && crateConfigs.${packageId}.procMacro or false then
      resolveInto "host" resolved
    else
      resolved;

  /*
    Core of the feature-resolution fixpoint. The cache (`featuresByPackageId`)
    maps each kind (`target`, `host`) and packageId to a feature *set* (an
    attrset `feature -> 1`) rather than a sorted list, so the fold merges with
    `//` and detects convergence with attrset equality instead of
    re-concatenating and re-sorting the accumulated feature list on every step.
    `featuresByKind` projects the result back to canonical sorted lists.

    With `splitHost`, build dependencies, proc-macros and everything they
    depend on are resolved into `host` (with `forHost`), for the platform
    `hostTarget`; otherwise everything goes into `target`.
  */
  mergePackageFeaturesImpl =
    {
      crateConfigs ? crates,
      packageId,
      rootPackageId ? packageId,
      features ? rootFeatures,
      dependencyPath ? [ crates.${packageId}.crateName ],
      featuresByPackageId ? {
        target = { };
        host = { };
      },
      target,
      hostTarget ? target,
      splitHost ? false,
      # Whether this crate is resolved into `host`.
      forHost ? false,
      # Adds devDependencies to the crate with rootPackageId.
      runTests ? false,
      ...
    }@args:
    assert (builtins.isAttrs crateConfigs);
    assert (builtins.isString packageId);
    assert (builtins.isString rootPackageId);
    assert (builtins.isList features);
    assert (builtins.isList dependencyPath);
    assert (builtins.isAttrs featuresByPackageId);
    assert (builtins.isAttrs target);
    assert (builtins.isAttrs hostTarget);
    assert (builtins.isBool splitHost);
    assert (builtins.isBool forHost);
    assert (builtins.isBool runTests);
    let
      kind = if forHost then "host" else "target";
      crateConfig = crateConfigs."${packageId}" or (builtins.throw "Package not found: ${packageId}");
      enabledFeatures = expandAndEnableFeatures (crateConfig.features or { }) (
        (crateConfig.dependencies or [ ]) ++ (crateConfig.buildDependencies or [ ])
      ) (normalizeDefaultFeature crateConfig features);
      # Whether `dependency` of this crate is resolved into `host`.
      isHostDependency =
        dependency: forHost || (splitHost && isProcMacroDependency crateConfigs dependency);
      # Resolver "1" filters build dependencies for `target`, as it always
      # did.
      buildDependencyTarget = if splitHost then hostTarget else target;
      resolveDependencies =
        cache: dependencyTarget: isHost: dependencies:
        assert (builtins.isAttrs cache);
        assert (builtins.isList dependencies);
        let
          enabledDependencies = filterEnabledDependencies {
            inherit dependencies;
            target = dependencyTarget;
            featureMap = crateConfig.features or { };
            features = enabledFeatures;
          };
        in
        lib.foldl (
          cache: dependency:
          let
            inherit (dependency) packageId;
            forHost = isHost dependency;
            dependencyKind = if forHost then "host" else "target";
            cacheFeatures = cache.${dependencyKind}.${packageId} or { };
            # Normalized as the dependency itself will: the cache holds
            # normalized features, so with a raw "default" the check
            # below would fail on every edge to a crate without a
            # `default` feature, and resolve its dependencies again for
            # every path to it.
            requestedFeatures = normalizeDefaultFeature (crateConfigs.${packageId} or { }) (
              dependencyFeatures enabledFeatures dependency
            );
            # The incoming feature list is small; merge it into the set.
            combinedFeatures = cacheFeatures // listToSet requestedFeatures;
          in
          if cache.${dependencyKind} ? ${packageId} && cacheFeatures == combinedFeatures then
            cache
          else
            mergePackageFeaturesImpl {
              features = builtins.attrNames combinedFeatures;
              featuresByPackageId = cache;
              inherit
                crateConfigs
                packageId
                target
                hostTarget
                splitHost
                forHost
                runTests
                rootPackageId
                ;
            }
        ) cache enabledDependencies;
      cacheWithSelf =
        let
          cacheFeatures = featuresByPackageId.${kind}.${packageId} or { };
          combinedFeatures = cacheFeatures // listToSet enabledFeatures;
        in
        featuresByPackageId
        // {
          ${kind} = featuresByPackageId.${kind} // {
            "${packageId}" = combinedFeatures;
          };
        };
      cacheWithDependencies =
        resolveDependencies cacheWithSelf (if forHost then hostTarget else target) isHostDependency
          (
            crateConfig.dependencies or [ ]
            ++ lib.optionals (
              runTests
              && packageId == rootPackageId
              # A proc-macro is also tested as a crate for the build platform,
              # see `mergeRootFeatures`.
              && (!forHost || crateConfig.procMacro or false)
            ) (crateConfig.devDependencies or [ ])
          );
      cacheWithAll = resolveDependencies cacheWithDependencies (
        if forHost then hostTarget else buildDependencyTarget
      ) (_: splitHost || forHost) (crateConfig.buildDependencies or [ ]);
    in
    cacheWithAll;

  /*
    Returns the enabled dependencies given the enabled (expanded) features.

    featureMap is the crate's feature map. It tells which optional
    dependencies have no implicit feature of their own name (see
    `depsWithoutImplicitFeature`).
  */
  filterEnabledDependencies =
    {
      dependencies,
      features,
      target,
      featureMap ? { },
    }:
    assert (builtins.isList dependencies);
    assert (builtins.isList features);
    assert (builtins.isAttrs target);
    assert (builtins.isAttrs featureMap);

    let
      # Identical for every dep in this call; build the predicate arg once.
      targetArgs = { inherit features target; };
      withoutImplicitFeature = depsWithoutImplicitFeature featureMap;
    in
    lib.filter (
      dep:
      (dep.target or (features: true)) targetArgs
      && (
        !(dep.optional or false)
        || builtins.any (doesFeatureEnableDependency withoutImplicitFeature dep) features
      )
    ) dependencies;

  /*
    Returns the names (renames, if renamed) of the dependencies that have no
    implicit feature of their own name, as an attrset `name -> 1`.

    Cargo defines an implicit feature `<name> = [ "dep:<name>" ]` for an
    optional dependency only if no feature refers to it as `dep:<name>` and
    the crate has no feature `<name>` of its own. `cargo metadata` lists that
    implicit feature in the feature map, so an entry that is exactly
    `<name> = [ "dep:<name>" ]` counts as implicit here; so does an empty one,
    as before (feature maps without `dep:` entries).
    https://doc.rust-lang.org/cargo/reference/features.html#optional-dependencies
  */
  depsWithoutImplicitFeature =
    featureMap:
    assert (builtins.isAttrs featureMap);
    listToSet (
      lib.concatMap (
        feature:
        let
          entries = featureMap.${feature};
          isImplicit = entries == [ "dep:${feature}" ] || entries == [ ];
        in
        lib.optional (!isImplicit) feature
        ++ lib.concatMap (
          entry:
          let
            depName = lib.removePrefix "dep:" entry;
          in
          lib.optional (lib.hasPrefix "dep:" entry && depName != feature) depName
        ) entries
      ) (builtins.attrNames featureMap)
    );

  /*
    Returns whether the given (expanded) feature enables the given optional
    dependency: `dep:<name>` and `<name>/<feature>` do, and so does the
    implicit feature `<name>` where Cargo defines one. Where it does not
    (`withoutImplicitFeature ? <name>`), a feature named `<name>` is the
    crate's own feature: it enables the dependency only through a
    `dep:<name>` it expands to.
  */
  doesFeatureEnableDependency =
    withoutImplicitFeature: dependency:
    # Callers partially apply this once per dependency, then test every feature,
    # so hoist the dep-invariant strings out of the per-feature comparison.
    let
      name = dependency.rename or dependency.name;
      hasImplicitFeature = !(withoutImplicitFeature ? ${name});
      depName = "dep:" + name;
      prefix = "${name}/";
      len = builtins.stringLength prefix;
    in
    feature:
    (hasImplicitFeature && feature == name)
    || feature == depName
    || builtins.substring 0 len feature == prefix;

  /*
    Expands inputFeatures with featureMap and adds the features of enabled
    optional dependencies (`enableFeatures`), until the crate's own features
    that `enableFeatures` adds (see there) are expanded too, e.g.
    `serde = [ "dep:serde" "tinystr/serde" ]` enabled by `serde/derive`.
    Implicit features (`<name> = [ "dep:<name>" ]`) add nothing new and are
    not expanded again.
  */
  expandAndEnableFeatures =
    featureMap: dependencies: inputFeatures:
    let
      expanded = expandFeatures featureMap inputFeatures;
      enabled = enableFeatures featureMap dependencies expanded;
      isImplicitFeature = feature: featureMap.${feature} == [ "dep:${feature}" ];
      addedOwnFeatures = builtins.filter (
        feature:
        featureMap ? ${feature} && !(isImplicitFeature feature) && !(builtins.elem feature expanded)
      ) enabled;
    in
    if addedOwnFeatures == [ ] then
      enabled
    else
      expandAndEnableFeatures featureMap dependencies enabled;

  /*
    Returns the expanded features for the given inputFeatures by applying the
    rules in featureMap.

    featureMap is an attribute set which maps feature names to lists of further
    feature names to enable in case this feature is selected.
  */
  expandFeatures =
    featureMap: inputFeatures:
    assert (builtins.isAttrs featureMap);
    assert (builtins.isList inputFeatures);
    let
      # Transitive closure of `inputFeatures` under `featureMap`. `seen`
      # tracks already-expanded features so each is visited at most once;
      # this also breaks feature cycles (issue #209).
      expandFeaturesNoCycle =
        seen: features:
        builtins.foldl' (
          acc: feature:
          if acc ? ${feature} then
            acc
          else
            expandFeaturesNoCycle (acc // { ${feature} = 1; }) (featureMap.${feature} or [ ])
        ) seen features;
      seen = expandFeaturesNoCycle { } inputFeatures;
    in
    sortedUnique (builtins.attrNames seen);

  /*
    This function adds optional dependencies as features if they are enabled
    indirectly by dependency features. This function mimics Cargo's behavior
    described in a note at:
    https://doc.rust-lang.org/nightly/cargo/reference/features.html#dependency-features

    Like Cargo, it adds the feature `<name>` of an enabled optional dependency
    only where the crate has such a feature:
    - the implicit feature, which Cargo defines only if no feature of
      featureMap names the dependency as `dep:<name>`: it is added however
      the dependency is enabled;
    - otherwise, a feature `<name>` the crate defines itself (e.g. reqwest's
      `rustls`, which enables more than the `rustls` dependency): it is added
      only by `<name>/<feature>` (not `<name>?/<feature>`, not `dep:<name>`).
    https://doc.rust-lang.org/cargo/reference/features.html#optional-dependencies

    The added features are not expanded: see `expandAndEnableFeatures`.
  */
  enableFeatures =
    featureMap: dependencies: features:
    assert (builtins.isAttrs featureMap);
    assert (builtins.isList features);
    assert (builtins.isList dependencies);
    let
      withoutImplicitFeature = depsWithoutImplicitFeature featureMap;
      additionalFeatures = lib.concatMap (
        dependency:
        assert (builtins.isAttrs dependency);
        let
          name = dependency.rename or dependency.name;
          hasImplicitFeature = !(withoutImplicitFeature ? ${name});
          enabled = builtins.any (doesFeatureEnableDependency withoutImplicitFeature dependency) features;
          enabledByDependencyFeature = builtins.any (lib.hasPrefix "${name}/") features;
        in
        lib.optional (
          (dependency.optional or false)
          && ((hasImplicitFeature && enabled) || (enabledByDependencyFeature && featureMap ? ${name}))
        ) name
      ) dependencies;
    in
    sortedUnique (features ++ additionalFeatures);

  /*
    Returns the actual features for the given dependency.

    features: The features of the crate that refers this dependency.
  */
  dependencyFeatures =
    features: dependency:
    assert (builtins.isList features);
    assert (builtins.isAttrs dependency);
    let
      defaultOrNil = if dependency.usesDefaultFeatures or true then [ "default" ] else [ ];
      explicitFeatures = dependency.features or [ ];
      additionalDependencyFeatures =
        let
          name = dependency.rename or dependency.name;
          # `<name>/<feature>` and `<name>?/<feature>`. With substring rather
          # than lib.hasPrefix/removePrefix: this runs for every feature of
          # every dependency in each step of the feature resolution.
          strong = name + "/";
          weak = name + "?/";
          strongLength = builtins.stringLength strong;
          weakLength = strongLength + 1;
          extractFeature =
            feature:
            let
              length = builtins.stringLength feature;
            in
            if builtins.substring 0 strongLength feature == strong then
              [ (builtins.substring strongLength (length - strongLength) feature) ]
            else if builtins.substring 0 weakLength feature == weak then
              [ (builtins.substring weakLength (length - weakLength) feature) ]
            else
              [ ];
        in
        builtins.concatMap extractFeature features;
    in
    defaultOrNil ++ explicitFeatures ++ additionalDependencyFeatures;

  # Builds a feature set (attrset `feature -> 1`) from a list of feature names.
  listToSet =
    features:
    builtins.listToAttrs (
      map (feature: {
        name = feature;
        value = 1;
      }) features
    );

  # Sorts and removes duplicates from a list of strings.
  sortedUnique =
    features:
    assert (builtins.isList features);
    # attrNames returns keys in ascending string order, so the result is
    # sorted and deduplicated. The feature-merge fixpoint relies on this
    # canonical order to detect convergence.
    builtins.attrNames (listToSet features);

  deprecationWarning =
    message: value:
    if strictDeprecation then
      builtins.throw "strictDeprecation enabled, aborting: ${message}"
    else
      builtins.trace message value;
}
