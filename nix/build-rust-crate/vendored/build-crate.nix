{
  lib,
  stdenv,
  mkRustcDepArgs,
  mkRustcFeatureArgs,
  needUnstableCLI,
  rustc,
}:

{
  crateName,
  version,
  dependencies,
  crateFeatures,
  crateRenames,
  libName,
  release,
  libPath,
  crateType,
  metadata,
  crateBin,
  hasCrateBin,
  extraRustcOpts,
  verbose,
  colors,
  buildTests,
  codegenUnits,
  capLints,
  useClippy,
  edition ? null,
  buildDoctests ? false,
  testKinds ? null,
  checkOnly ? false,
  buildTargets ? null,
  crateExamples ? [ ],
  crateBenches ? [ ],
  testsWithoutHarness ? [ ],
  rustdocOf ? null,
  rustdocLintFlags ? [ ],
}:

let
  baseRustcOpts = [
    (if release then "-C opt-level=3" else "-C debuginfo=2")
    "-C codegen-units=${toString codegenUnits}"
    "--remap-path-prefix=$NIX_BUILD_TOP=/"
    # Map the unpacked source root to a stable, crate-identifying path.
    # Sources from fetchCrate unpack to $NIX_BUILD_TOP/<crateName>-<version>,
    # so the prefix above already yields /<crateName>-<version>/src/... and
    # this remap is a no-op for them. Sources supplied via a custom `src`
    # (lib.fileset.toSource, lib.cleanSource, a flake's `self`) all unpack to
    # a fixed basename like `source`, so without this every such crate
    # collapses to /source/src/... — losing crate identity in panic
    # backtraces, file!() expansions, debuginfo, and coverage maps. rustc
    # applies remaps last-match-wins, so this more-specific prefix wins
    # for everything under the source root (including OUT_DIR, which
    # configure-crate.nix places at $sourceRoot/target/build/); the
    # broader $NIX_BUILD_TOP remap above remains as a fallback for any
    # path that happens to fall outside $sourceRoot.
    "--remap-path-prefix=$NIX_BUILD_TOP/$sourceRoot=/${crateName}-${version}"
    # When the rust-src component is present (common with rust-overlay
    # toolchains), rustc unvirtualises libstd source paths. Panic
    # locations from monomorphised generic std code then embed the
    # toolchain store path in .rodata, pulling the entire toolchain into
    # the closure. Remap to a stable placeholder to break the reference.
    "--remap-path-prefix=${rustc}=/rustc"
    (mkRustcDepArgs dependencies crateRenames)
    (mkRustcFeatureArgs crateFeatures)
  ]
  ++ lib.optionals (stdenv.hostPlatform != stdenv.buildPlatform) [
    "--target"
    stdenv.hostPlatform.rust.rustcTargetSpec
  ]
  ++ lib.optionals (needUnstableCLI dependencies) [
    "-Z"
    "unstable-options"
  ]
  ++ extraRustcOpts
  # since rustc 1.42 the "proc_macro" crate is part of the default crate prelude
  # https://github.com/rust-lang/cargo/commit/4d64eb99a4#diff-7f98585dbf9d30aa100c8318e2c77e79R1021-R1022
  ++ lib.optional (lib.elem "proc-macro" crateType) "--extern proc_macro"
  ++
    lib.optional (stdenv.hostPlatform.linker == "lld" && rustc ? llvmPackages.lld) # Needed when building for targets that use lld. e.g. 'wasm32-unknown-unknown'
      "-C linker=${rustc.llvmPackages.lld}/bin/lld"
  ++ lib.optional (
    stdenv.hasCC && stdenv.hostPlatform.linker != "lld"
  ) "-C linker=${stdenv.cc}/bin/${stdenv.cc.targetPrefix}cc"
  # checkOnly: like `cargo check`, only the metadata, no code.
  ++ lib.optional checkOnly "--emit=metadata";
  rustcMeta = "-C metadata=${metadata} -C extra-filename=-${metadata}";

  # build the final rustc arguments that can be different between different
  # crates
  libRustcOpts = lib.concatStringsSep " " (
    baseRustcOpts ++ [ rustcMeta ] ++ (map (x: "--crate-type ${x}") crateType)
  );

  binRustcOpts = lib.concatStringsSep " " baseRustcOpts;

  # Like cargo, only libraries that can be linked by Rust code have
  # documentation tests.
  doctestable = lib.any (
    t:
    lib.elem t [
      "lib"
      "rlib"
      "proc-macro"
    ]
  ) crateType;

  # The arguments of `rustdoc --test` for the documentation tests of the
  # library, besides those that buildRustCrate only knows during the build
  # (from the build script and the dependencies' link flags). Like cargo, these
  # are the arguments of the library's build without codegen options.
  doctestRustdocOpts = lib.concatStringsSep " " (
    [
      (mkRustcDepArgs dependencies crateRenames)
      (mkRustcFeatureArgs crateFeatures)
    ]
    ++ lib.optional (edition != null) "--edition ${edition}"
    ++ lib.optionals (stdenv.hostPlatform != stdenv.buildPlatform) [
      "--target"
      stdenv.hostPlatform.rust.rustcTargetSpec
    ]
    ++ lib.optionals (needUnstableCLI dependencies) [
      "-Z"
      "unstable-options"
    ]
    # Like cargo: rustdoc expands the library again.
    ++ lib.optionals (lib.elem "proc-macro" crateType) [
      "--crate-type proc-macro"
      "--extern proc_macro"
    ]
    ++ lib.optional (
      stdenv.hostPlatform.linker == "lld" && rustc ? llvmPackages.lld
    ) "-C linker=${rustc.llvmPackages.lld}/bin/lld"
    ++ lib.optional (
      stdenv.hasCC && stdenv.hostPlatform.linker != "lld"
    ) "-C linker=${stdenv.cc}/bin/${stdenv.cc.targetPrefix}cc"
  );

  build_bin = if buildTests then "build_bin_test" else "build_bin";

  # With `buildTargets`, the targets to build besides the library: "bins",
  # "examples" and "benches". Without it (`null`), the binaries.
  buildsTarget =
    target: if buildTargets == null then target == "bins" else lib.elem target buildTargets;

  # Whether all `requiredFeatures` of a target are enabled, in any order.
  haveRequiredFeatures =
    target: lib.all (feature: lib.elem feature crateFeatures) (target.requiredFeatures or [ ]);

  # The make recipes that build the examples and the benchmarks
  # (`buildTargets`) to target/examples and target/benches, named after their
  # targets, like cargo names them. Examples of other crate types than "bin"
  # (e.g. "cdylib") are libraries. Benchmarks with the default harness are
  # compiled with `--test`, as cargo does, the others are plain executables.
  # Those whose required features aren't enabled are left out, like binaries.
  targetRecipes =
    let
      q = arg: lib.replaceStrings [ "$" ] [ "$$" ] (lib.escapeShellArg arg);
      examples = lib.optionals (buildsTarget "examples") (
        map (
          example:
          let
            crateTypes = example.crateType or [ "bin" ];
          in
          if crateTypes == [ "bin" ] then
            "build_bin ${q example.name} ${q example.path} target/examples"
          else
            "build_example_lib ${q example.name} ${q example.path} ${lib.concatMapStringsSep " " q crateTypes}"
        ) (lib.filter haveRequiredFeatures crateExamples)
      );
      benches = lib.optionals (buildsTarget "benches") (
        map (
          bench:
          if bench.harness or true then
            "build_bench_test ${q bench.name} ${q bench.path}"
          else
            "build_bin ${q bench.name} ${q bench.path} target/benches"
        ) (lib.filter haveRequiredFeatures crateBenches)
      );
    in
    examples ++ benches;

  # Builds the examples and the benchmarks, in parallel with make, as the
  # binaries.
  buildExamplesAndBenches =
    lib.optionalString (buildsTarget "examples" || buildsTarget "benches") (
      lib.concatMapStrings (
        target:
        lib.optionalString (!haveRequiredFeatures target) ''
          echo ${
            lib.escapeShellArg "${target.name} not compiled due to not having all of the required features -- ${builtins.toJSON target.requiredFeatures} -- enabled."
          }
        ''
      ) (lib.optionals (buildsTarget "examples") crateExamples ++ lib.optionals (buildsTarget "benches") crateBenches)
      + ''
        # buildTargets: the examples and the benchmarks.
        mkdir -p target/examples target/benches
        build_bench_test() {
          EXTRA_RUSTC_FLAGS="--test $EXTRA_RUSTC_FLAGS" build_bin "$1" "$2" target/benches
        }
        # An example of other crate types than "bin", e.g. "cdylib": name,
        # file, crate types.
        build_example_lib() {
          local crate_name=$1
          local crate_name_=$(echo $crate_name | tr '-' '_')
          local main_file=$2
          shift 2
          local crate_types=()
          for t in "$@"; do
            crate_types+=(--crate-type "$t")
          done
          echo_build_heading $crate_name $main_file
          CARGO_CRATE_NAME="''${CRATE_NAME_OVERRIDE-$crate_name_}" noisily env "''${CARGO_BIN_EXE_ENV[@]}" "''${RUSTC_DRIVER:-rustc}" \
            --crate-name $crate_name_ \
            $main_file \
            "''${crate_types[@]}" \
            $BIN_RUSTC_OPTS \
            --out-dir target/examples \
            -L dependency=target/deps \
            $LINK \
            $EXTRA_LINK_ARGS \
            $EXTRA_LIB \
            --cap-lints $CAP_LINTS \
            $BUILD_OUT_DIR \
            $EXTRA_BUILD \
            $EXTRA_FEATURES \
            $EXTRA_RUSTC_FLAGS \
            --color ''${colors}
        }
      ''
      + lib.optionalString (targetRecipes != [ ]) ''
        export BIN_RUSTC_OPTS LINK EXTRA_LINK_ARGS EXTRA_LINK_ARGS_BINS EXTRA_LIB \
               BUILD_OUT_DIR EXTRA_BUILD EXTRA_FEATURES EXTRA_RUSTC_FLAGS CAP_LINTS${exportRustcDriver}
        export -f build_bin build_bench_test build_example_lib echo_build_heading noisily echo_colored echo_error
        {
          printf 'SHELL = %s\n' "$BASH"
          printf '%s' ${
            lib.escapeShellArg (
              lib.concatStrings (
                lib.imap0 (
                  i: recipe: ".PHONY: t${toString i}\nall: t${toString i}\nt${toString i}:\n\t${recipe}\n"
                ) targetRecipes
              )
            )
          }
        } | make --no-print-directory -j"''${NIX_BUILD_CORES:-1}" -f -
      ''
    );

  # testsWithoutHarness: build_bin_test compiles these integration tests as
  # cargo does with `harness = false`: programs with a `main` function of
  # their own. A function, so that the builds of other crates and lib.sh stay
  # the same.
  testsWithoutHarnessPrelude = lib.optionalString (buildTests && testsWithoutHarness != [ ]) ''
    # testsWithoutHarness: not with `--test`.
    build_bin_test() {
      local mode=--test
      case "$2" in
        ${lib.concatMapStringsSep "|" lib.escapeShellArg testsWithoutHarness}) mode="--cfg test" ;;
      esac
      EXTRA_RUSTC_FLAGS="$mode $EXTRA_RUSTC_FLAGS" build_bin "$1" "$2"
    }
  '';

  # With `testKinds`, a test build compiles only the test executables of
  # those kinds ("lib", "bin", "test") and what they need: the library
  # itself (an rlib) only for the tests of the binaries, the integration
  # tests and the documentation tests, the binaries for
  # CARGO_BIN_EXE_<name> only for integration tests, as cargo does.
  # Without it (`null`), all of them.
  selectedTestKinds = buildTests && testKinds != null;
  buildsTestKind = kind: !selectedTestKinds || lib.elem kind testKinds;

  # Whether the crate has binaries to build, if that is known without
  # looking at the sources (`null` if they are detected, as below).
  hasBins =
    if lib.length crateBin > 0 || hasCrateBin then
      lib.any (
        bin:
        !(bin ? requiredFeatures)
        || lib.intersectLists bin.requiredFeatures crateFeatures == bin.requiredFeatures
      ) crateBin
    else
      null;

  # Sets TEST_FILES (the integration tests, as they are built below),
  # HAS_INTEGRATION_TESTS and TEST_KINDS_BUILD_LIB (whether the library
  # itself is built: for the tests of the binaries, the integration tests and
  # the documentation tests).
  testKindsPrelude = lib.optionalString selectedTestKinds (
    ''
      # testKinds: what the selected kinds of tests need.
      TEST_FILES=()
    ''
    + lib.optionalString (buildsTestKind "test") ''
      if [ -d tests ]; then
        while IFS= read -r -d ''' file; do
          TEST_FILES+=("$file")
        done < <(
          find tests -maxdepth 1 \( -type f -o -type l \) -a -name '*.rs' -print0
          find tests/ -mindepth 2 -maxdepth 2 \( -type f -o -type l \) -a -name 'main.rs' -print0
        )
      fi
    ''
    + ''
      HAS_INTEGRATION_TESTS=
      if [[ ''${#TEST_FILES[@]} -gt 0 ]]; then
        HAS_INTEGRATION_TESTS=1
      fi
      TEST_KINDS_BUILD_LIB=$HAS_INTEGRATION_TESTS
    ''
    + lib.optionalString (buildsTestKind "bin") (
      if hasBins == true then
        "TEST_KINDS_BUILD_LIB=1\n"
      else if hasBins == null then
        ''
          for i in src/main.rs src/bin/*.rs; do
            if [ -e "$i" ]; then
              TEST_KINDS_BUILD_LIB=1
              break
            fi
          done
        ''
      else
        ""
    )
    + lib.optionalString (buildDoctests && doctestable) "TEST_KINDS_BUILD_LIB=1\n"
  );
  libGuardOpen = lib.optionalString selectedTestKinds ''
    if [ -n "$TEST_KINDS_BUILD_LIB" ]; then
  '';
  libGuardClose = lib.optionalString selectedTestKinds "\nfi";

  # make runs build_bin in new shells, which only see exported variables:
  # without RUSTC_DRIVER, they would compile the binaries with rustc instead
  # of clippy-driver. Only with useClippy, so that other builds stay the same:
  # build_bin falls back to rustc.
  exportRustcDriver = lib.optionalString useClippy " RUSTC_DRIVER";

  # checkOnly: rustc writes the metadata of the library to
  # target/lib/lib<name>-<metadata>.rmeta instead of the .rlib that build_lib
  # passes to the binaries and tests with `--extern`, and that of a binary or
  # test executable to <out dir>/lib<name>.rmeta instead of the executable
  # that build_bin renames: build_bin first creates an (executable, for
  # CARGO_BIN_EXE_<name>) empty placeholder for it.
  checkOnlyPrelude = lib.optionalString checkOnly ''
    # checkOnly: the metadata of the library, and placeholders for the
    # executables.
    eval "build_bin_with_code() $(declare -f build_bin | tail -n +2)"
    build_bin() {
      local out_dir="''${3:-target/bin}"
      local placeholder="$out_dir/$(echo $1 | tr '-' '_')"
      mkdir -p "$out_dir"
      touch "$placeholder"
      chmod +x "$placeholder"
      build_bin_with_code "$@"
    }
    export -f build_bin_with_code
    externLibMetadata() {
      if [[ -n "$EXTRA_LIB" ]]; then
        ${
          if lib.elem "proc-macro" crateType then
            "externProcMacro"
          else
            ''EXTRA_LIB=" --extern $CRATE_NAME=target/lib/lib$CRATE_NAME-${metadata}.rmeta"''
        }
      fi
    }
    ${lib.optionalString (lib.elem "proc-macro" crateType) ''
      # rustc runs a proc-macro to expand the code that uses it, so the
      # metadata isn't enough: like `cargo check`, compile it for the binaries
      # and the integration tests of its own package, if there are any. Not to
      # target/lib, which is installed, and without reporting lints again.
      externProcMacro() {
        local lib="target/proc-macro/lib$CRATE_NAME-${metadata}$LIB_EXT" src=src/lib.rs i used=
        for i in ${
          lib.optionalString (buildsTestKind "bin" && hasBins == null) "src/main.rs src/bin/*.rs"
        } ${lib.optionalString (buildsTestKind "bin" && hasBins == true) "."} ${
          lib.optionalString (buildTests && buildsTestKind "test") "tests"
        }; do
          if [[ -e "$i" ]]; then used=1; fi
        done
        EXTRA_LIB=""
        [[ -n "$used" ]] || return 0
        if [[ -e "$LIB_PATH" ]]; then src="$LIB_PATH"; fi
        if [[ ! -e "$lib" ]]; then
          RUSTC_DRIVER=rustc CAP_LINTS=allow \
            LIB_RUSTC_OPTS="''${LIB_RUSTC_OPTS/--emit=metadata/--emit=link}" \
            build_lib "$src"
          mkdir -p target/proc-macro
          mv "target/lib/$(basename "$lib")" "$lib"
        fi
        EXTRA_LIB=" --extern $CRATE_NAME=$lib"
      }
    ''}
  '';
  checkOnlyExternLib = lib.optionalString checkOnly "\nexternLibMetadata";
  # checkOnly: the metadata of the library's test executable must not
  # replace that of the library.
  libTestFlags = lib.optionalString checkOnly ''EXTRA_RUSTC_FLAGS="-C extra-filename=-${metadata}-test $EXTRA_RUSTC_FLAGS" '';

  # rustdocOf: the arguments of rustdoc for documenting the library and
  # the binaries, like cargo passes them (see install-rustdoc.sh): those of
  # the library's build without codegen and link options, and the lints of
  # rustc and rustdoc.
  rustdocOpts = lib.concatStringsSep " " (
    [
      (mkRustcDepArgs dependencies crateRenames)
      (mkRustcFeatureArgs crateFeatures)
      "--crate-version ${version}"
    ]
    ++ lib.optional (edition != null) "--edition ${edition}"
    ++ lib.optionals (stdenv.hostPlatform != stdenv.buildPlatform) [
      "--target"
      stdenv.hostPlatform.rust.rustcTargetSpec
    ]
    ++ lib.optionals (needUnstableCLI dependencies) [
      "-Z"
      "unstable-options"
    ]
    ++ rustdocLintFlags
  );
  # Only for the library: rustdoc expands a proc-macro crate as one.
  rustdocLibOpts = lib.optionalString (lib.elem "proc-macro" crateType) "--crate-type proc-macro --extern proc_macro";

  # rustdocOf: the binaries to document, those that the build compiles,
  # without those with `doc = false` in `crateBin`.
  rustdocBins =
    if lib.length crateBin > 0 then
      lib.concatMapStringsSep "\n" (
        bin:
        lib.optionalString
          (
            (
              !(bin ? requiredFeatures)
              || lib.intersectLists bin.requiredFeatures crateFeatures == bin.requiredFeatures
            )
            && (bin.doc or true)
          )
          ''
            BIN_NAME='${bin.name or crateName}'
            ${
              if !bin ? path then
                ''
                  BIN_PATH=""
                  search_for_bin_path "$BIN_NAME"
                ''
              else
                ''
                  BIN_PATH='${bin.path}'
                ''
            }
            RUSTDOC_BINS["$BIN_NAME"]="$BIN_PATH"
          ''
      ) crateBin
    else if !hasCrateBin then
      ''
        if [[ -e src/main.rs ]]; then
          RUSTDOC_BINS["${crateName}"]=src/main.rs
        fi
        for i in src/bin/*.rs; do #*/
          [ -e "$i" ] || continue
          RUSTDOC_BINS["$(basename $i .rs)"]="$i"
        done
      ''
    else
      "";

  # cargo sets CARGO_CRATE_NAME per target: here to the library's name, and
  # build_bin, build_example_lib and install_rustdoc to that of each other
  # target. Another value than the library's name was set explicitly, e.g. by a
  # crate override or `cargo:rustc-env`: CRATE_NAME_OVERRIDE keeps it for all
  # targets. Exported, since make runs build_bin in new shells.
  setCargoCrateName = ''
    unset CRATE_NAME_OVERRIDE
    export CARGO_CRATE_NAME="''${CARGO_CRATE_NAME-$CRATE_NAME}"
    if [[ "$CARGO_CRATE_NAME" != "$CRATE_NAME" ]]; then
      export CRATE_NAME_OVERRIDE="$CARGO_CRATE_NAME"
    fi
  '';

  # rustdocOf: instead of compiling the crate, find out what install_rustdoc
  # (install-rustdoc.sh) needs to document it.
  rustdocBuildPhase = ''
    runHook preBuild

    # rustdocOf: what to document with rustdoc, see install-rustdoc.sh.
    LIB_PATH="${libPath}"
    LIB_NAME="${libName}"
    LIB_EXT="${stdenv.hostPlatform.extensions.library}"
    CRATE_NAME='${lib.replaceStrings [ "-" ] [ "_" ] libName}'
    ${setCargoCrateName}
    RUSTDOC_LIB_SRC=""
    if [[ -e "$LIB_PATH" ]]; then
      RUSTDOC_LIB_SRC="$LIB_PATH"
    elif [[ -e src/lib.rs ]]; then
      RUSTDOC_LIB_SRC=src/lib.rs
    fi
    RUSTDOC_LIB_OPTS="${rustdocLibOpts}"
    # The library of the build, for documenting the binaries.
    RUSTDOC_LIB_DIR="${rustdocOf.lib}/lib"
    RUSTDOC_METADATA="${rustdocOf.metadata}"
    declare -gA RUSTDOC_BINS=()
    ${rustdocBins}
    RUSTDOC="${rustc}/bin/rustdoc"
    RUSTDOC_SHELL="${stdenv.shell}"
    RUSTDOC_OPTS="${rustdocOpts}"
    RUSTDOC_CAP_LINTS="${capLints}"

    runHook postBuild
  '';

  # Shell snippet that builds a binary target to target/cargo-bin-exe/
  # so integration tests can exec it via CARGO_BIN_EXE_<name>.
  buildBinForTests = bin: ''
    mkdir -p target/cargo-bin-exe
    BIN_NAME='${bin.name or crateName}'
    ${
      if !bin ? path then
        ''
          BIN_PATH=""
          search_for_bin_path "$BIN_NAME"
        ''
      else
        ''
          BIN_PATH='${bin.path}'
        ''
    }
    build_bin "$BIN_NAME" "$BIN_PATH" target/cargo-bin-exe
  '';
in
if rustdocOf != null then
  rustdocBuildPhase
else
''
  runHook preBuild

  # configure & source common build functions
  RUSTC_DRIVER="${if useClippy then "clippy-driver" else "rustc"}"
  LIB_RUSTC_OPTS="${libRustcOpts}"
  BIN_RUSTC_OPTS="${binRustcOpts}"
  LIB_EXT="${stdenv.hostPlatform.extensions.library}"
  LIB_PATH="${libPath}"
  LIB_NAME="${libName}"
  CAP_LINTS="${capLints}"

  CRATE_NAME='${lib.replaceStrings [ "-" ] [ "_" ] libName}'
  ${setCargoCrateName}
  setup_link_paths
  ${testsWithoutHarnessPrelude}${checkOnlyPrelude}${testKindsPrelude}
  ${libGuardOpen}if [[ -e "$LIB_PATH" ]]; then
     build_lib "$LIB_PATH"
  elif [[ -e src/lib.rs ]]; then
     build_lib src/lib.rs
  fi${libGuardClose}${checkOnlyExternLib}

  ${
    # When building tests, first build the real (non-test) binaries so
    # integration tests can exec them via CARGO_BIN_EXE_<name>. They go
    # to target/cargo-bin-exe/ to avoid colliding with the --test
    # harnesses written to target/bin/. After building, populate the
    # CARGO_BIN_EXE_ENV array so subsequent rustc invocations see the
    # env vars (via `env` prefix in lib.sh, which unlike bash `export`
    # accepts hyphenated names).
    lib.optionalString (buildTests && buildsTestKind "test") (
      lib.optionalString selectedTestKinds ''
        if [ -n "$HAS_INTEGRATION_TESTS" ]; then
      ''
      + lib.concatMapStringsSep "\n" (
        bin:
        let
          haveRequiredFeature =
            if bin ? requiredFeatures then
              lib.intersectLists bin.requiredFeatures crateFeatures == bin.requiredFeatures
            else
              true;
        in
        lib.optionalString haveRequiredFeature (buildBinForTests bin)
      ) crateBin
      + lib.optionalString (lib.length crateBin == 0 && !hasCrateBin) ''
        if [[ -e src/main.rs ]]; then
          mkdir -p target/cargo-bin-exe
          build_bin ${crateName} src/main.rs target/cargo-bin-exe
        fi
        for i in src/bin/*.rs; do
          [ -e "$i" ] || continue
          mkdir -p target/cargo-bin-exe
          build_bin "$(basename $i .rs)" "$i" target/cargo-bin-exe
        done
      ''
      + ''
        if [ -d target/cargo-bin-exe ]; then
          for b in target/cargo-bin-exe/*; do
            [ -x "$b" ] || continue
            name=$(basename "$b")
            CARGO_BIN_EXE_ENV+=("CARGO_BIN_EXE_$name=$out/bin/$name")
          done
        fi
      ''
      + lib.optionalString selectedTestKinds "fi"
    )
  }

  ${lib.optionalString buildTests ''
    ${lib.optionalString (buildsTestKind "lib") ''
      if [[ -e "$LIB_PATH" ]]; then
         ${libTestFlags}build_lib_test "$LIB_PATH"
      elif [[ -e src/lib.rs ]]; then
         ${libTestFlags}build_lib_test src/lib.rs
      fi${checkOnlyExternLib}''}${
      lib.optionalString (buildDoctests && doctestable) (
        "\n"
        + ''
          # For the `doctest` output, see install-doctest.sh.
          if [[ -e "$LIB_PATH" ]]; then
             DOCTEST_LIB_SRC="$LIB_PATH"
          elif [[ -e src/lib.rs ]]; then
             DOCTEST_LIB_SRC=src/lib.rs
          fi
          DOCTEST_RUSTDOC="${rustc}/bin/rustdoc"
          DOCTEST_SHELL="${stdenv.shell}"
          DOCTEST_RUSTDOC_OPTS="${doctestRustdocOpts}"
        ''
      )
    }
  ''}

  declare -A BINS

  ${lib.optionalString (lib.length crateBin > 0) (
    lib.concatMapStringsSep "\n" (
      bin:
      let
        haveRequiredFeature =
          if bin ? requiredFeatures then
            # Check that all element in requiredFeatures are also present in crateFeatures
            lib.intersectLists bin.requiredFeatures crateFeatures == bin.requiredFeatures
          else
            true;
      in
      if haveRequiredFeature then
        ''
          mkdir -p target/bin
          BIN_NAME='${bin.name or crateName}'
          ${
            if !bin ? path then
              ''
                BIN_PATH=""
                search_for_bin_path "$BIN_NAME"
              ''
            else
              ''
                BIN_PATH='${bin.path}'
              ''
          }
            BINS["$BIN_NAME"]="$BIN_PATH"
        ''
      else
        ''
          echo Binary ${bin.name or crateName} not compiled due to not having all of the required features -- ${lib.escapeShellArg (builtins.toJSON bin.requiredFeatures)} -- enabled.
        ''
    ) crateBin
  )}

  ${lib.optionalString (buildTests && buildsTestKind "test") (
    if selectedTestKinds then
      # testKinds: like the binaries, in parallel with make.
      ''
        # Build all the files in the `tests` directory (TEST_FILES, see
        # testKindsPrelude) as test binaries.
        if [[ ''${#TEST_FILES[@]} -gt 0 ]]; then
          mkdir -p target/bin
          export BIN_RUSTC_OPTS LINK EXTRA_LINK_ARGS EXTRA_LINK_ARGS_BINS EXTRA_LIB \
                 BUILD_OUT_DIR EXTRA_BUILD EXTRA_FEATURES EXTRA_RUSTC_FLAGS CAP_LINTS${exportRustcDriver}
          export -f build_bin build_bin_test build_bin_test_file echo_build_heading noisily echo_colored echo_error
          # make's shells don't inherit arrays: CARGO_BIN_EXE_ENV as code.
          CARGO_BIN_EXE_ENV_DECL=$(declare -p CARGO_BIN_EXE_ENV 2>/dev/null || true)
          export CARGO_BIN_EXE_ENV_DECL
          # rustc writes a test executable to target/bin/<name with `_` for
          # `-`> before build_bin renames it, so tests whose names only differ
          # in `-` and `_` are built one after the other, in one make target:
          # first those with a `-` in their name, which build_bin then moves
          # to their own name, last the one without, whose executable stays.
          # Not in the order of `find`, which depends on the file system.
          declare -A _testGroup=() _testGroupLast=()
          _testGroups=()
          for _f in "''${TEST_FILES[@]}"; do
            # The name, as in build_bin_test_file.
            _name=''${_f//\//_}
            _name=''${_name#tests_}
            _name=''${_name%.rs}
            if [[ "$_f" == */main.rs ]]; then
              _name=''${_name%_main}
            fi
            _n=''${_name//-/_}
            # Quoted for the shell, then `$` escaped for make.
            printf -v _q '%q' "$_f"
            _q=''${_q//\$/\$\$}
            if [[ -z "''${_testGroup[$_n]+set}" ]]; then
              _testGroups+=("$_n")
              _testGroup[$_n]=""
            fi
            if [[ "$_name" == "$_n" ]]; then
              # Another file with the same name (e.g. tests/foo.rs and
              # tests/foo/main.rs) is still built, as without testKinds.
              if [[ -n "''${_testGroupLast[$_n]:-}" ]]; then
                _testGroup[$_n]+="''${_testGroupLast[$_n]} && "
              fi
              _testGroupLast[$_n]="build_bin_test_file $_q"
            else
              _testGroup[$_n]+="build_bin_test_file $_q && "
            fi
          done
          # As for the binaries below: synthetic .PHONY targets. The output of
          # each target in one piece.
          {
            printf 'SHELL = %s\n' "$BASH"
            for _i in "''${!_testGroups[@]}"; do
              printf '.PHONY: t%d\nall: t%d\nt%d:\n\teval "$$CARGO_BIN_EXE_ENV_DECL"; %s\n' \
                "$_i" "$_i" "$_i" "''${_testGroup[''${_testGroups[$_i]}]}''${_testGroupLast[''${_testGroups[$_i]}]:-true}"
            done
          } | make --no-print-directory --output-sync=target -j"''${NIX_BUILD_CORES:-1}" -f -
        fi
      ''
    else
      ''
        # When tests are enabled build all the files in the `tests` directory as
        # test binaries.
        if [ -d tests ]; then
          # find all the .rs files (or symlinks to those) in the tests directory, no subdirectories
          find tests -maxdepth 1 \( -type f -o -type l \) -a -name '*.rs' -print0 | while IFS= read -r -d ''' file; do
            mkdir -p target/bin
            build_bin_test_file "$file"
          done

          # find all the subdirectories of tests/ that contain a main.rs file as
          # that is also a test according to cargo
          find tests/ -mindepth 1 -maxdepth 2 \( -type f -o -type l \) -a -name 'main.rs' -print0 | while IFS= read -r -d ''' file; do
            mkdir -p target/bin
            build_bin_test_file "$file"
          done

        fi
      ''
  )}

  # If crateBin is empty and hasCrateBin is not set then we must try to
  # detect some kind of bin target based on some files that might exist.
  ${lib.optionalString (lib.length crateBin == 0 && !hasCrateBin) ''
    if [[ -e src/main.rs ]]; then
      mkdir -p target/bin
      BINS["${crateName}"]="src/main.rs"
    fi
    for i in src/bin/*.rs; do #*/
      mkdir -p target/bin
      BINS["$(basename $i .rs)"]="$i"
    done
  ''}

  ${
    lib.optionalString (!(buildsTestKind "bin")) ''
      # testKinds: not the tests of the binaries.
      BINS=()
    ''
  }${
    lib.optionalString (!(buildsTarget "bins")) ''
      # buildTargets: not the binaries.
      BINS=()
    ''
  }${lib.optionalString selectedTestKinds ''
    # testKinds: record the binaries whose tests are built, one name per
    # line, for callers that tell the test executables apart
    # (target/cargo-bin-exe exists only with integration tests).
    mkdir -p target
    for _n in "''${!BINS[@]}"; do
      printf '%s\n' "$_n"
    done >target/test-bins
  ''}if [[ ''${#BINS[@]} -gt 0 ]]; then
    export BIN_RUSTC_OPTS LINK EXTRA_LINK_ARGS EXTRA_LINK_ARGS_BINS EXTRA_LIB \
           BUILD_OUT_DIR EXTRA_BUILD EXTRA_FEATURES EXTRA_RUSTC_FLAGS CAP_LINTS${exportRustcDriver}
    export -f build_bin build_bin_test echo_build_heading noisily echo_colored echo_error
    # Generate a Makefile and pipe it to make, which handles parallel execution
    # and the jobserver protocol natively so rustc invocations share a token pool.
    # Targets use synthetic names (b0, b1, …) and are declared .PHONY so that a
    # file/dir in the source tree matching a binary name cannot cause make to
    # skip the build, and so that binary names never collide with make syntax
    # or the `all` target.
    {
      printf 'SHELL = %s\n' "$BASH"
      _i=0
      for _n in "''${!BINS[@]}"; do
        # Escape `$` for make; other metachars are confined to the quoted
        # recipe string where only `$` is special to make.
        _en=''${_n//\$/\$\$}
        _ep=''${BINS[$_n]//\$/\$\$}
        printf '.PHONY: b%d\nall: b%d\nb%d:\n\t${build_bin} "%s" "%s"\n' \
          "$_i" "$_i" "$_i" "$_en" "$_ep"
        _i=$((_i + 1))
      done
    } | make --no-print-directory -j"''${NIX_BUILD_CORES:-1}" -f -
  fi

  ${buildExamplesAndBenches}# Remove object files to avoid "wrong ELF type"
  find target -type f -name "*.o" -print0 | xargs -0 rm -f
  runHook postBuild
''
