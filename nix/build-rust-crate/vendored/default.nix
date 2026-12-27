# Code for buildRustCrate, a Nix function that builds Rust code, just
# like Cargo, but using Nix instead.
#
# This can be useful for deploying packages with NixOps, and to share
# binary dependencies between projects.

{
  lib,
  stdenv,
  defaultCrateOverrides,
  fetchCrate,
  pkgsBuildBuild,
  rustc,
  cargo,
  clippy,
  jq,
  libiconv,
  # Controls codegen parallelization for all crates.
  # May be overridden on a per-crate level.
  # See <https://doc.rust-lang.org/rustc/codegen-options/index.html#codegen-units>
  defaultCodegenUnits ? 1,
  # Whether build scripts get CARGO_CFG_TARGET_HAS_ATOMIC and
  # CARGO_CFG_TARGET_FEATURE from `rustc --print cfg`, like with cargo.
  # May be overridden on a per-crate level (`targetCfgFromRustc`).
  defaultTargetCfgFromRustc ? false,
}:

let
  # Create rustc arguments to link against the given list of dependencies
  # and renames.
  #
  # See docs for crateRenames below.
  mkRustcDepArgs =
    dependencies: crateRenames:
    lib.concatMapStringsSep " " (
      dep:
      let
        normalizeName = lib.replaceStrings [ "-" ] [ "_" ];
        extern = normalizeName dep.libName;
        # Find a choice that matches in name and optionally version.
        findMatchOrUseExtern =
          choices:
          lib.findFirst (choice: (!(choice ? version) || choice.version == dep.version or "")) {
            rename = extern;
          } choices;
        name =
          if lib.hasAttr dep.crateName crateRenames then
            let
              choices = crateRenames.${dep.crateName};
            in
            normalizeName (if builtins.isList choices then (findMatchOrUseExtern choices).rename else choices)
          else
            extern;
        opts = lib.optionalString (dep.stdlib or false) "noprelude:";
        filename =
          if lib.any (x: x == "lib" || x == "rlib") dep.crateType then
            "${dep.metadata}.rlib"
          # Adjust lib filename for crates of type proc-macro. Proc macros are compiled/run on the build platform architecture.
          else if (lib.attrByPath [ "procMacro" ] false dep) then
            "${dep.metadata}${stdenv.buildPlatform.extensions.library}"
          else
            "${dep.metadata}${stdenv.hostPlatform.extensions.library}";
      in
      " --extern ${opts}${name}=${dep.lib}/lib/lib${extern}-${filename}"
    ) dependencies;

  # Create feature arguments for rustc.
  mkRustcFeatureArgs = lib.concatMapStringsSep " " (f: ''--cfg feature=\"${f}\"'');

  # Translate a Cargo.toml `[lints]` table into rustc flags.
  #
  # See <https://doc.rust-lang.org/cargo/reference/manifest.html#the-lints-section>.
  #
  # Cargo normally translates `[lints.<tool>]` entries into `-A`/`-W`/`-D`/`-F`
  # flags when invoking rustc. Since buildRustCrate calls rustc directly we
  # must perform that translation ourselves.
  #
  # Example:
  #
  #   lintsToRustcFlags {
  #     rust = {
  #       unsafe_code = "forbid";
  #       unused = { level = "deny"; priority = -1; };
  #     };
  #     clippy.all = "warn";
  #   }
  #   => [ "-D unused" "-W clippy::all" "-F unsafe_code" ]
  #
  # Entries are sorted by ascending priority (default 0) so that lower-priority
  # groups are emitted first and can be overridden by higher-priority specific
  # lints — matching cargo's behaviour where later rustc flags win.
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
      toolPrefix = tool: if tool == "rust" then "" else "${tool}::";
      normalize =
        val:
        if builtins.isString val then
          {
            level = val;
            priority = 0;
          }
        else
          { priority = 0; } // val;
      entries = lib.concatMap (
        tool:
        lib.mapAttrsToList (
          name: val:
          let
            e = normalize val;
          in
          {
            inherit (e) priority;
            flag = "${levelFlag.${e.level}} ${toolPrefix tool}${name}";
          }
        ) lints.${tool}
      ) (builtins.attrNames lints);
      sorted = lib.sort (a: b: a.priority < b.priority) entries;
    in
    map (e: e.flag) sorted;

  # Whether we need to use unstable command line flags
  #
  # Currently just needed for standard library dependencies, which have a
  # special "noprelude:" modifier. If in later versions of Rust this is
  # stabilized we can account for that here, too, so we don't opt into
  # instability unnecessarily.
  needUnstableCLI = dependencies: lib.any (dep: dep.stdlib or false) dependencies;

  # `lib.unique` for lists of derivations, in O(n log n) instead of O(n^2)
  # time (and without copying the list for each element): the same elements
  # in the same order, the first of each, since `==` compares derivations by
  # their `outPath`. Evaluation-only: the derivations stay the same.
  uniqueDrvs =
    drvs:
    map (e: e.drv) (
      builtins.genericClosure {
        startSet = map (drv: {
          key = drv.outPath;
          inherit drv;
        }) drvs;
        operator = _: [ ];
      }
    );

  inherit (import ./log.nix { inherit lib; }) noisily echo_colored;

  configureCrate = import ./configure-crate.nix {
    inherit
      lib
      stdenv
      echo_colored
      noisily
      mkRustcDepArgs
      mkRustcFeatureArgs
      ;
  };

  installCrate = import ./install-crate.nix { inherit lib stdenv; };
in

/*
  The overridable pkgs.buildRustCrate function.
  *
  * Any unrecognized parameters will be passed as to
  * the underlying stdenv.mkDerivation.
*/
crate_:
lib.makeOverridable
  (
    # The rust compiler to use.
    {
      rust ? rustc,
      # The cargo package to use for getting some metadata.
      #
      # Default: pkgs.cargo
      cargo ? cargo,
      # Whether to compile the crate's library, binary, and test targets with
      # `clippy-driver` instead of `rustc`. Build scripts (`build.rs`) keep
      # plain `rustc` — they are typically auto-generated and clippy findings
      # there are not actionable.
      #
      # `clippy-driver` wraps `rustc_driver` with extra lint passes and emits
      # link-compatible `.rlib`/`.rmeta`, so dependency crates built with plain
      # `rustc` are still usable; only the crate being linted needs this flag.
      #
      # Note that the default `capLints` of `"allow"` suppresses ALL lints,
      # including clippy's. Set `capLints = "warn"` (or `"forbid"`) or supply
      # a `lints` table — otherwise `useClippy` is a silent no-op. Lint flags
      # such as `-D warnings` or `-W clippy::pedantic` go through the regular
      # `extraRustcOpts` (clippy-driver forwards rustc flags unchanged).
      #
      # Example: true
      # Default: false
      useClippy,
      # The clippy package providing `clippy-driver`. Only consulted when
      # `useClippy = true`. Override this together with `rust` when using a
      # toolchain (rust-overlay, Fenix) that bundles its own `clippy-driver`,
      # so the sysroot matches.
      #
      # Default: pkgs.clippy
      clippy ? clippy,
      # Whether to build a release version (`true`) or a debug
      # version (`false`). Debug versions are faster to build
      # but might be much slower at runtime.
      release,
      # Whether to print rustc invocations etc.
      #
      # Example: false
      # Default: true
      verbose,
      # A list of rust/cargo features to enable while building the crate.
      # Example: [ "std" "async" ]
      features,
      # Additional native build inputs for building this crate.
      nativeBuildInputs,
      # Additional build inputs for building this crate.
      #
      # Example: [ pkgs.openssl ]
      buildInputs,
      # Allows to override the parameters to buildRustCrate
      # for any rust dependency in the transitive build tree.
      #
      # Default: pkgs.defaultCrateOverrides
      #
      # Example:
      #
      # pkgs.defaultCrateOverrides // {
      #   hello = attrs: { buildInputs = [ openssl ]; };
      # }
      crateOverrides,
      # Rust library dependencies, i.e. other libraries that were built
      # with buildRustCrate.
      dependencies,
      # Rust build dependencies, i.e. other libraries that were built
      # with buildRustCrate and are used by a build script.
      buildDependencies,
      # Rust dev-dependencies, i.e. other libraries that were built
      # with buildRustCrate and are linked only when `buildTests = true`.
      # Mirrors Cargo's `[dev-dependencies]`: ignored for the regular
      # lib/bin build, appended to `dependencies` for the test build.
      #
      # Default: []
      devDependencies,
      # Specify the "extern" name of a library if it differs from the library target.
      # See above for an extended explanation.
      #
      # Default: no renames.
      #
      # Example:
      #
      # `crateRenames` supports two formats.
      #
      # The simple version is an attrset that maps the
      # `crateName`s of the dependencies to their alternative
      # names.
      #
      # ```nix
      # {
      #   my_crate_name = "my_alternative_name";
      #   # ...
      # }
      # ```
      #
      # The extended version is also keyed by the `crateName`s but allows
      # different names for different crate versions:
      #
      # ```nix
      # {
      #   my_crate_name = [
      #       { version = "1.2.3"; rename = "my_alternative_name01"; }
      #       { version = "3.2.3"; rename = "my_alternative_name03"; }
      #   ]
      #   # ...
      # }
      # ```
      #
      # This roughly corresponds to the following snippet in Cargo.toml:
      #
      # ```toml
      # [dependencies]
      # my_alternative_name01 = { package = "my_crate_name", version = "0.1" }
      # my_alternative_name03 = { package = "my_crate_name", version = "0.3" }
      # ```
      #
      # Dependencies which use the lib target name as extern name, do not need
      # to be specified in the crateRenames, even if their crate name differs.
      #
      # Including multiple versions of a crate is very popular during
      # ecosystem transitions, e.g. from futures 0.1 to futures 0.3.
      crateRenames,
      # A list of extra options to pass to rustc.
      #
      # Example: [ "-Z debuginfo=2" ]
      # Default: []
      extraRustcOpts,
      # A list of extra options to pass to rustc when building a build.rs.
      #
      # Example: [ "-Z debuginfo=2" ]
      # Default: []
      extraRustcOptsForBuildRs,
      # Extra rustc options for proc-macro crates, replacing
      # `extraRustcOpts`. Lets callers keep instrumentation flags
      # (sanitizers, coverage) off host dylibs, mirroring Cargo's
      # behaviour of not applying RUSTFLAGS to host artifacts.
      # Default: null (inherit `extraRustcOpts`)
      extraRustcOptsForProcMacro,
      # The lint level cap passed to rustc via `--cap-lints`.
      # See <https://doc.rust-lang.org/rustc/lints/levels.html#capping-lints>.
      #
      # rustc honours only the first `--cap-lints` it sees, so appending a
      # second one via `extraRustcOpts` has no effect. Use this parameter
      # instead if you need lints to fire (e.g. when running clippy).
      #
      # When left at `null`, resolves to `"allow"` if `lints` is empty (the
      # usual case for third-party dependencies), or `"forbid"` if `lints`
      # is set (so your own crate's lint policy actually applies).
      #
      # Example: "warn"
      # Default: null (auto: "allow" or "forbid" depending on `lints`)
      capLints,
      # Lint configuration mirroring Cargo.toml's `[lints]` table.
      # See <https://doc.rust-lang.org/cargo/reference/manifest.html#the-lints-section>.
      #
      # Keys are tool names (`rust`, `clippy`, `rustdoc`); values are attrsets
      # mapping lint names to either a level string (`"allow"`, `"warn"`,
      # `"force-warn"`, `"deny"`, `"forbid"`) or an attrset
      # `{ level = "..."; priority = <int>; }`. Lower priorities are emitted
      # first so that higher-priority (more specific) lints can override them.
      #
      # Setting a non-empty `lints` raises the default `capLints` from
      # `"allow"` to `"forbid"` so the lints actually fire.
      #
      # Example:
      #   {
      #     rust = {
      #       unsafe_code = "forbid";
      #       unused = { level = "deny"; priority = -1; };
      #     };
      #     clippy.all = "warn";
      #   }
      # Default: {}
      lints,
      # Whether to enable building tests.
      # Use true to enable.
      # Default: false
      buildTests,
      # Whether to also install what is needed to run the library's
      # documentation tests (`rustdoc --test`) into the `doctest` output, see
      # install-doctest.sh. Only with `buildTests = true`.
      # Default: false
      buildDoctests,
      # With `buildTests = true`, the kinds of test executables to build, as a
      # list of "lib" (the library's unit tests), "bin" (the binaries' unit
      # tests) and "test" (the integration tests), like cargo's `--lib`,
      # `--bins` and `--tests`. The library itself and the binaries (for
      # CARGO_BIN_EXE_<name>) are then only built where these tests or the
      # documentation tests (`buildDoctests`) need them, and the integration
      # tests are compiled in parallel. `null` builds all of them.
      # Default: null
      testKinds,
      # Whether to only check the crate's own targets, like `cargo check`
      # (and `cargo clippy`, with `useClippy`): compile them with
      # `--emit=metadata`, without code generation, linking or test
      # executables. The binaries and tests are checked against the
      # library's metadata (`.rmeta`). The build script and the dependencies
      # are built as usual. Lints (and with `useClippy`, clippy's) are
      # reported as in a full build, apart from the few that only code
      # generation finds. The output has only the `.rmeta` files, so nothing
      # can depend on the crate or run it. Not with `buildDoctests`.
      # Default: false
      checkOnly,
      # The targets to build besides the library, as a list of "bins" (the
      # binaries), "examples" (the examples of `crateExamples`, into
      # `$out/examples`) and "benches" (the benchmarks of `crateBenches`,
      # into `$out/benches`), like cargo's `--bins`, `--examples` and
      # `--benches`. The library, if there is one, is always built: the
      # other targets link it. Examples and benchmarks are built with the
      # `devDependencies`, like with cargo. `null` builds the binaries. Not
      # with `buildTests` or `checkOnly`.
      # Default: null
      buildTargets,
      # The files of the integration tests with `harness = false` in
      # Cargo.toml, e.g. `[ "tests/custom.rs" ]`: `buildTests` compiles them,
      # like cargo, as plain executables with `--cfg test`, not with `--test`.
      # Default: []
      testsWithoutHarness,
      # A build of this crate with the same arguments, i.e. the derivation
      # of buildRustCrate without `rustdocOf`. If set, the derivation
      # doesn't compile the crate but installs what is needed to document it
      # with rustdoc later, like `cargo doc`, see install-rustdoc.sh: the
      # program `bin/run-rustdoc`, the sources and links to the
      # dependencies. The build script doesn't run again: its output (the
      # `--cfg`s, `cargo:rustc-env` variables and `OUT_DIR`) is that of the
      # build, whose library the binaries are documented against.
      # Default: null
      rustdocOf,
      # Passed to stdenv.mkDerivation.
      preUnpack,
      # Passed to stdenv.mkDerivation.
      postUnpack,
      # Passed to stdenv.mkDerivation.
      prePatch,
      # Passed to stdenv.mkDerivation.
      patches,
      # Passed to stdenv.mkDerivation.
      postPatch,
      # Passed to stdenv.mkDerivation.
      preConfigure,
      # Passed to stdenv.mkDerivation.
      postConfigure,
      # Passed to stdenv.mkDerivation.
      preBuild,
      # Passed to stdenv.mkDerivation.
      postBuild,
      # Passed to stdenv.mkDerivation.
      preInstall,
      # Passed to stdenv.mkDerivation.
      postInstall,
    }:

    let
      crate = crate_ // (lib.attrByPath [ crate_.crateName ] (attr: { }) crateOverrides crate_);
      dependencies_ = dependencies;
      buildDependencies_ = buildDependencies;
      devDependencies_ = devDependencies;
      processedAttrs = [
        "src"
        "propagatedBuildInputs"
        "nativeBuildInputs"
        "buildInputs"
        "crateBin"
        "crateLib"
        "libName"
        "libPath"
        "buildDependencies"
        "dependencies"
        "devDependencies"
        "features"
        "crateRenames"
        "crateName"
        "version"
        "build"
        "authors"
        "colors"
        "edition"
        "buildTests"
        "buildDoctests"
        "testKinds"
        "checkOnly"
        "buildTargets"
        "crateExamples"
        "crateBenches"
        "testsWithoutHarness"
        "rustdocOf"
        "codegenUnits"
        "targetCfgFromRustc"
        "links"
        "capLints"
        "lints"
      ];
      extraDerivationAttrs = removeAttrs crate processedAttrs;
      nativeBuildInputs_ = nativeBuildInputs;
      buildInputs_ = buildInputs;
      extraRustcOpts_ = extraRustcOpts;
      extraRustcOptsForBuildRs_ = extraRustcOptsForBuildRs;
      extraRustcOptsForProcMacro_ = extraRustcOptsForProcMacro;
      buildTests_ = buildTests;
      buildDoctests_ =
        if checkOnly && buildTests && buildDoctests then
          throw "buildRustCrate: checkOnly of ${crate.crateName} doesn't work with buildDoctests, which need the library"
        else
          buildTests && buildDoctests;
      testKinds_ =
        let
          kinds = [
            "lib"
            "bin"
            "test"
          ];
        in
        if testKinds == null then
          null
        else if builtins.isList testKinds && lib.all (kind: lib.elem kind kinds) testKinds then
          testKinds
        else
          throw "buildRustCrate: testKinds of ${crate.crateName} must be null or a list of \"lib\", \"bin\" and \"test\"";
      buildTargets_ =
        let
          targets = [
            "bins"
            "examples"
            "benches"
          ];
        in
        if buildTargets == null then
          null
        else if !(builtins.isList buildTargets && lib.all (t: lib.elem t targets) buildTargets) then
          throw "buildRustCrate: buildTargets of ${crate.crateName} must be null or a list of \"bins\", \"examples\" and \"benches\""
        else if buildTests || checkOnly then
          throw "buildRustCrate: buildTargets of ${crate.crateName} doesn't work with buildTests or checkOnly"
        else
          buildTargets;
      # Whether the examples or benchmarks are built, which use the
      # dev-dependencies.
      buildsExamplesOrBenches =
        buildTargets_ != null && (lib.elem "examples" buildTargets_ || lib.elem "benches" buildTargets_);
      # The examples and benchmarks, like `crateBin`: `{ name; path;
      # requiredFeatures ? [ ]; }`, examples with `crateType` (default
      # `[ "bin" ]`), benchmarks with `harness` (default `true`).
      crateExamples = crate.crateExamples or [ ];
      crateBenches = crate.crateBenches or [ ];
      procMacro = lib.attrByPath [ "procMacro" ] false crate;
      # For proc-macros, prefer the *ForProcMacro variant at each level
      # (crate attr, override arg) and fall back to extraRustcOpts.
      crateExtraRustcOpts =
        if procMacro && crate ? extraRustcOptsForProcMacro then
          crate.extraRustcOptsForProcMacro
        else
          crate.extraRustcOpts or [ ];
      overrideExtraRustcOpts =
        if procMacro && extraRustcOptsForProcMacro_ != null then
          extraRustcOptsForProcMacro_
        else
          extraRustcOpts_;
      # Whether the build script gets CARGO_CFG_TARGET_HAS_ATOMIC and
      # CARGO_CFG_TARGET_FEATURE like with cargo: from `rustc --print cfg` for
      # the target, with the crate's `extraRustcOpts` (e.g.
      # `-C target-feature=...`), as cargo passes RUSTFLAGS. Off by default,
      # since turning it on changes the derivations of all crates.
      targetCfgFromRustc = crate.targetCfgFromRustc or defaultTargetCfgFromRustc;
      resolvedLints = crate.lints or lints;
      lintFlags = lintsToRustcFlags resolvedLints;
      # Like cargo, rustdoc gets the lints of rustc and of rustdoc.
      rustdocLintFlags = lintsToRustcFlags (
        lib.filterAttrs (tool: _: tool == "rust" || tool == "rustdoc") resolvedLints
      );
      resolvedCapLints =
        let
          requested = crate.capLints or capLints;
        in
        if requested != null then
          requested
        else if resolvedLints != { } then
          "forbid"
        else
          "allow";

      # crate2nix has a hack for the old bash based build script that did split
      # entries at `,`. No we have to work around that hack.
      # https://github.com/kolloch/crate2nix/blame/5b19c1b14e1b0e5522c3e44e300d0b332dc939e7/crate2nix/templates/build.nix.tera#L89
      crateBin = lib.filter (bin: !(bin ? name && bin.name == ",")) (crate.crateBin or [ ]);
      hasCrateBin = crate ? crateBin;

      buildCrate = import ./build-crate.nix {
        inherit
          lib
          stdenv
          mkRustcDepArgs
          mkRustcFeatureArgs
          needUnstableCLI
          ;
        rustc = rust;
      };
    in
    stdenv.mkDerivation (
      rec {

        inherit (crate) crateName;
        inherit
          preUnpack
          postUnpack
          prePatch
          patches
          postPatch
          preConfigure
          postConfigure
          preBuild
          postBuild
          preInstall
          postInstall
          buildTests
          ;

        src = crate.src or (fetchCrate { inherit (crate) crateName version sha256; });
        name = "rust_${crate.crateName}-${crate.version}${lib.optionalString buildTests_ "-test"}${
          lib.optionalString (buildTargets_ != null) (lib.concatMapStrings (t: "-${t}") buildTargets_)
          + lib.optionalString (rustdocOf != null) "-rustdoc"
        }";
        version = crate.version;
        depsBuildBuild = [ pkgsBuildBuild.stdenv.cc ];
        nativeBuildInputs = [
          rust
          cargo
          jq
        ]
        ++ lib.optional useClippy clippy
        ++ lib.optionals stdenv.hasCC [ stdenv.cc ]
        ++ lib.optionals stdenv.buildPlatform.isDarwin [ libiconv ]
        ++ (crate.nativeBuildInputs or [ ])
        ++ nativeBuildInputs_;
        buildInputs =
          lib.optionals stdenv.hostPlatform.isDarwin [ libiconv ]
          ++ (crate.buildInputs or [ ])
          ++ buildInputs_
          ++ completePropagatedBuildInputs;
        # Dev-dependencies are only linked when building tests, mirroring
        # Cargo. When buildTests is false this is a no-op, so the metadata
        # hash and store path of normal lib/bin builds are unchanged.
        dependencies = map lib.getLib (
          dependencies_ ++ lib.optionals (buildTests_ || buildsExamplesOrBenches) devDependencies_
        );
        buildDependencies = map lib.getLib buildDependencies_;

        completeDeps = uniqueDrvs (dependencies ++ lib.concatMap (dep: dep.completeDeps) dependencies);
        completeBuildDeps = uniqueDrvs (
          buildDependencies
          ++ lib.concatMap (dep: dep.completeBuildDeps ++ dep.completeDeps) buildDependencies
        );

        # Propagated native build inputs from this crate and all transitive Rust
        # dependencies. Analogous to completeDeps but for native library deps:
        # a crate can declare `propagatedBuildInputs` in its override and they
        # will automatically be added to the buildInputs of every crate that
        # depends on it, without having to repeat them up the dependency tree.
        completePropagatedBuildInputs = lib.unique (
          (crate.propagatedBuildInputs or [ ])
          ++ lib.concatMap (dep: dep.completePropagatedBuildInputs or [ ]) dependencies
        );

        # Create a list of features that are enabled by the crate itself and
        # through the features argument of buildRustCrate. Exclude features
        # with a forward slash, since they are passed through to dependencies,
        # and dep: features, since they're internal-only and do nothing except
        # enable optional dependencies.
        crateFeatures = lib.optionals (crate ? features) (
          builtins.filter (f: !(lib.hasInfix "/" f || lib.hasPrefix "dep:" f)) (crate.features ++ features)
        );

        libName = if crate ? libName then crate.libName else crate.crateName;
        libPath = lib.optionalString (crate ? libPath) crate.libPath;

        # Seed the symbol hashes with something unique every time.
        # https://doc.rust-lang.org/1.0.0/rustc/metadata/loader/index.html#frobbing-symbols
        #
        # Two builds of a crate that end up in one closure (e.g. one for a
        # proc-macro's dependencies and one for the target, with other
        # settings) need different metadata, or rustc picks the wrong one.
        # Like cargo, the hash is independent of the order of the
        # dependencies and features. It includes what changes the compiled
        # library (other than through the dependencies), all of which are
        # inputs of the derivation anyway: the source, the codegen flags, the
        # build inputs, the hooks, the environment variables and the other
        # attributes of the derivation from the crate. Lint flags and
        # `capLints` don't change it.
        metadata =
          let
            # Like the derivation sees the value: path values by their store
            # path (not where they are), derivations by their output path,
            # without functions (which the derivation can't have).
            hashable =
              value:
              if builtins.isAttrs value then
                if value ? outPath || value ? __toString then
                  "${value}"
                else
                  lib.mapAttrs (_: hashable) (lib.filterAttrs (_: v: !builtins.isFunction v) value)
              else if builtins.isList value then
                map hashable (builtins.filter (v: !builtins.isFunction v) value)
              else if builtins.isPath value then
                "${value}"
              else
                value;
            # The paths of the build inputs that mkDerivation uses (see
            # pkgs/stdenv/generic/make-derivation.nix): of the input for the
            # right platforms (`splice`) and its `dev` output, without nulls.
            # Nested lists (deprecated) as mkDerivation leaves them.
            inputPaths =
              splice:
              lib.concatMap (
                input:
                if input == null then
                  [ ]
                else if builtins.isList input then
                  map (i: "${i}") (builtins.filter (i: i != null) (lib.flatten input))
                else
                  [ "${lib.getDev (input.__spliced.${splice} or input)}" ]
              );
            hashedMetadata = builtins.hashString "sha256" (
              builtins.toJSON (hashable {
                inherit
                  crateName
                  crateVersion
                  src
                  release
                  codegenUnits
                  build
                  edition
                  libName
                  libPath
                  crateLinks
                  crateRenames
                  crateAuthors
                  targetCfgFromRustc
                  ;
                # Sorted and deduplicated (attribute names are sorted).
                features = builtins.attrNames (lib.genAttrs crateFeatures (_: null));
                dependencies = lib.sort lib.lessThan (map (dep: dep.metadata) (dependencies ++ buildDependencies));
                target = stdenv.hostPlatform.rust.rustcTarget;
                extraRustcOpts = crateExtraRustcOpts ++ overrideExtraRustcOpts;
                extraRustcOptsForBuildRs = (crate.extraRustcOptsForBuildRs or [ ]) ++ extraRustcOptsForBuildRs_;
                nativeBuildInputs = inputPaths "buildHost" nativeBuildInputs;
                buildInputs = inputPaths "hostTarget" buildInputs;
                # The other attributes of the derivation: the hooks (of the
                # crate, else the argument), the patches, environment
                # variables, ... Not those that mkDerivation drops (or uses
                # only for checks, which buildRustCrate doesn't run).
                derivation =
                  removeAttrs
                    (
                      {
                        inherit
                          preUnpack
                          postUnpack
                          prePatch
                          patches
                          postPatch
                          preConfigure
                          postConfigure
                          preBuild
                          postBuild
                          preInstall
                          postInstall
                          ;
                      }
                      // extraDerivationAttrs
                    )
                    [
                      "meta"
                      "passthru"
                      "pos"
                      "checkInputs"
                      "nativeCheckInputs"
                      "installCheckInputs"
                      "nativeInstallCheckInputs"
                    ]
                  # The other dependency lists of the crate as mkDerivation
                  # takes them, too.
                  // lib.mapAttrs (name: splice: inputPaths splice extraDerivationAttrs.${name}) (
                    builtins.intersectAttrs extraDerivationAttrs {
                      depsBuildBuild = "buildBuild";
                      depsBuildBuildPropagated = "buildBuild";
                      propagatedNativeBuildInputs = "buildHost";
                      depsBuildTarget = "buildTarget";
                      depsBuildTargetPropagated = "buildTarget";
                      depsHostHost = "hostHost";
                      depsHostHostPropagated = "hostHost";
                      depsTargetTarget = "targetTarget";
                      depsTargetTargetPropagated = "targetTarget";
                    }
                  );
              })
            );
          in
          lib.substring 0 10 hashedMetadata;

        build = crate.build or "";
        # Either set to a concrete sub path to the crate root
        # or use `null` for auto-detect.
        workspace_member = crate.workspace_member or ".";
        crateAuthors = if crate ? authors && lib.isList crate.authors then crate.authors else [ ];
        crateDescription = crate.description or "";
        crateHomepage = crate.homepage or "";
        crateLicense = crate.license or "";
        crateLicenseFile = crate.license-file or "";
        crateLinks = crate.links or "";
        crateReadme = crate.readme or "";
        crateRepository = crate.repository or "";
        crateRustVersion = crate.rust-version or "";
        crateVersion = crate.version;
        crateType =
          if procMacro then
            [ "proc-macro" ]
          else if lib.attrByPath [ "plugin" ] false crate then
            [ "dylib" ]
          else
            (crate.type or [ "lib" ]);
        colors = lib.attrByPath [ "colors" ] "always" crate;
        extraLinkFlags = lib.concatStringsSep " " (crate.extraLinkFlags or [ ]);
        edition = crate.edition or null;
        codegenUnits = if crate ? codegenUnits then crate.codegenUnits else defaultCodegenUnits;
        extraRustcOpts =
          crateExtraRustcOpts
          ++ overrideExtraRustcOpts
          ++ lintFlags
          ++ (lib.optional (edition != null) "--edition ${edition}");
        extraRustcOptsForBuildRs =
          lib.optionals (crate ? extraRustcOptsForBuildRs) crate.extraRustcOptsForBuildRs
          ++ extraRustcOptsForBuildRs_
          ++ lintFlags
          ++ (lib.optional (edition != null) "--edition ${edition}");
        capLints = resolvedCapLints;

        configurePhase = configureCrate {
          inherit
            crateName
            crateType
            buildDependencies
            completeDeps
            completeBuildDeps
            crateDescription
            crateFeatures
            crateRenames
            libName
            build
            workspace_member
            release
            libPath
            crateVersion
            crateLinks
            extraLinkFlags
            extraRustcOpts
            extraRustcOptsForBuildRs
            targetCfgFromRustc
            capLints
            crateLicense
            crateLicenseFile
            crateReadme
            crateRepository
            crateRustVersion
            crateAuthors
            crateHomepage
            verbose
            colors
            codegenUnits
            rustdocOf
            ;
        };
        buildPhase = buildCrate {
          inherit
            crateName
            version
            dependencies
            crateFeatures
            crateRenames
            libName
            release
            libPath
            crateType
            metadata
            hasCrateBin
            crateBin
            verbose
            colors
            extraRustcOpts
            buildTests
            codegenUnits
            capLints
            useClippy
            edition
            ;
          buildDoctests = buildDoctests_;
          testKinds = testKinds_;
          inherit checkOnly;
          buildTargets = buildTargets_;
          inherit crateExamples crateBenches testsWithoutHarness;
          inherit rustdocOf rustdocLintFlags;
        };
        # checkOnly: nothing to strip in the metadata; rustdocOf: nothing
        # compiled.
        dontStrip = !release || checkOnly || rustdocOf != null;

        # We need to preserve metadata in .rlib, which might get stripped on macOS. See https://github.com/NixOS/nixpkgs/issues/218712
        stripExclude = [ "*.rlib" ];

        installPhase =
          if rustdocOf != null then
            ''
              runHook preInstall
              source ${./install-rustdoc.sh}
              install_rustdoc
              runHook postInstall
            ''
          else if checkOnly then
            ''
              runHook preInstall
              # checkOnly: the metadata of the crate's targets, see build-crate.nix.
              mkdir -p $out
              for dir in lib bin cargo-bin-exe; do
                if [ -d target/$dir ]; then
                  find target/$dir -maxdepth 1 -name '*.rmeta' -print0 \
                    | xargs --no-run-if-empty --null install -D -m 644 --target-directory $out/$dir
                fi
              done
              runHook postInstall
            ''
          else
            installCrate crateName metadata buildTests buildDoctests_ buildTargets_;

        # depending on the test setting we are either producing something with bins
        # and libs or just test binaries. With `buildDoctests`, the `doctest`
        # output has what is needed to run the library's documentation tests
        # later, see install-doctest.sh.
        outputs =
          if checkOnly || rustdocOf != null then
            [ "out" ]
          else if buildTests then
            [ "out" ] ++ lib.optional buildDoctests_ "doctest"
          else
            [
              "out"
              "lib"
            ];
        outputDev = if buildTests || checkOnly || rustdocOf != null then [ "out" ] else [ "lib" ];

        meta = {
          mainProgram = crateName;
          badPlatforms = [
            # Rust is currently unable to target the n32 ABI
            lib.systems.inspect.patterns.isMips64n32
          ];
        };
      }
      // extraDerivationAttrs
    )
  )
  {
    rust = crate_.rust or rustc;
    cargo = crate_.cargo or cargo;
    useClippy = crate_.useClippy or false;
    clippy = crate_.clippy or clippy;
    release = crate_.release or true;
    verbose = crate_.verbose or true;
    extraRustcOpts = [ ];
    extraRustcOptsForBuildRs = [ ];
    extraRustcOptsForProcMacro = null;
    capLints = null;
    lints = { };
    features = [ ];
    nativeBuildInputs = [ ];
    buildInputs = [ ];
    crateOverrides = defaultCrateOverrides;
    preUnpack = crate_.preUnpack or "";
    postUnpack = crate_.postUnpack or "";
    prePatch = crate_.prePatch or "";
    patches = crate_.patches or [ ];
    postPatch = crate_.postPatch or "";
    preConfigure = crate_.preConfigure or "";
    postConfigure = crate_.postConfigure or "";
    preBuild = crate_.preBuild or "";
    postBuild = crate_.postBuild or "";
    preInstall = crate_.preInstall or "";
    postInstall = crate_.postInstall or "";
    dependencies = crate_.dependencies or [ ];
    buildDependencies = crate_.buildDependencies or [ ];
    devDependencies = crate_.devDependencies or [ ];
    crateRenames = crate_.crateRenames or { };
    buildTests = crate_.buildTests or false;
    buildDoctests = crate_.buildDoctests or false;
    testKinds = crate_.testKinds or null;
    checkOnly = crate_.checkOnly or false;
    buildTargets = crate_.buildTargets or null;
    testsWithoutHarness = crate_.testsWithoutHarness or [ ];
    rustdocOf = crate_.rustdocOf or null;
  }
