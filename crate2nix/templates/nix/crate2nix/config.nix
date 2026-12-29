# The `crate2nixConfig` module of the generated Cargo.nix: its options, and
# the functions that evaluate it and apply it to the crates.
#
# The generated Cargo.nix includes this file as `internal.crate2nixConfigLib`.
# Documentation:
# https://nix-community.github.io/crate2nix/30_building/20_crate2nix_config/
#
# The option reference of the docs is generated from the options here: after
# changing them, run docs/regenerate_options.sh.
{
  lib,
  # crate2nix's `buildRustCrateForPkgs` for the base configs, or null if it
  # isn't available.
  crate2nixBuildRustCrateForPkgs ? null,
}:
let
  inherit (lib) mkOption types;

  /*
    Settings of `buildRustCrate` that aren't options of a layer, with a hint
    what to do instead. Layers accept any name (`freeformType`), so that
    `resolve` reports these, and names that are typos, with the layer and
    the files that define it, and suggests only real options.
  */
  rejectedHints = {
    features = "crate2nix resolves the features of all crates before building them. Set the features of the workspace members with the `rootFeatures` option (or argument), and those of dependencies in Cargo.toml.";
    dependencies = "dependencies come from Cargo.toml. To drop the dependencies of a workspace-hack crate, use `dropDependencies = true`, otherwise `overrideBuildRustCrateArgs`.";
    buildDependencies = "dependencies come from Cargo.toml. To drop the dependencies of a workspace-hack crate, use `dropDependencies = true`, otherwise `overrideBuildRustCrateArgs`.";
    devDependencies = "dev-dependencies come from Cargo.toml.";
    crateName = "the name comes from Cargo.toml.";
    version = "the version comes from Cargo.toml. Use the key `crates.\"<name>@<version>\"` to configure one version of a crate.";
    edition = "the edition comes from Cargo.toml.";
    crateBin = "the targets come from Cargo.toml. Use `overrideBuildRustCrateArgs` if you really need to change them.";
    procMacro = "the targets come from Cargo.toml.";
    type = "the crate types come from Cargo.toml.";
    release = "use cargo profiles: the `cargoProfile` and `cargoProfiles` options (or arguments), see https://nix-community.github.io/crate2nix/32_configuring/60_profiles/";
    codegenUnits = "use cargo profiles, e.g. `cargoProfiles.release.package.<name>.codegen-units`, see https://nix-community.github.io/crate2nix/32_configuring/60_profiles/";
    buildTests = "test builds are separate attributes (`testBuildOnly` of the workspace members, `runTests`); configure them under `test.build`.";
    useClippy = "clippy isn't a setting of the build. It runs as a check of its own: set `checks.clippy.enable = true`, see https://nix-community.github.io/crate2nix/37_testing/10_checks/";
    devInputs = "the inputs for dev shells aren't a setting of one kind of build: set `devInputs` in the layer itself or in its `buildPlatform` or `targetPlatform`, see https://nix-community.github.io/crate2nix/30_building/60_dev_shell/";
    doc = "a crate is documented once, for the platform it is built for: set `doc` in the layer itself, not in `buildPlatform`, `targetPlatform` or `test.build`, see https://nix-community.github.io/crate2nix/30_building/50_api_docs/";
  };

  # The arguments of `buildRustCrate` (nixpkgs' and crate2nix's), which
  # `env` can't set: they aren't environment variables.
  buildRustCrateArguments = [
    "authors"
    "build"
    "buildDependencies"
    "buildDoctests"
    "buildInputs"
    "buildTests"
    "capLints"
    "codegenUnits"
    "colors"
    "crateBin"
    "crateLib"
    "crateName"
    "crateOverrides"
    "crateRenames"
    "dependencies"
    "devDependencies"
    "edition"
    "extraLinkFlags"
    "extraRustcOpts"
    "extraRustcOptsForBuildRs"
    "extraRustcOptsForProcMacro"
    "features"
    "libName"
    "libPath"
    "links"
    "lints"
    "nativeBuildInputs"
    "patches"
    "postBuild"
    "postConfigure"
    "postInstall"
    "postPatch"
    "postUnpack"
    "preBuild"
    "preConfigure"
    "preInstall"
    "prePatch"
    "preUnpack"
    "procMacro"
    "propagatedBuildInputs"
    "release"
    "sha256"
    "src"
    "targetCfgFromRustc"
    "type"
    "useClippy"
    "verbose"
    "version"
    "workspace_member"
  ];

  # Attributes of the derivation that `stdenv.mkDerivation` or
  # `buildRustCrate` set and that `env` mustn't overwrite: they aren't
  # environment variables of the build either.
  derivationAttributes = [
    "args"
    "builder"
    "configurePhase"
    "buildPhase"
    "checkPhase"
    "installPhase"
    "dontStrip"
    "meta"
    "name"
    "outputs"
    "passthru"
    "phases"
    "pname"
    "stdenv"
    "system"
  ];

  # Whether an attribute `name` of a crate override (or a name in
  # `devInputs.env`) is an environment variable for the dev shell: neither
  # an argument of `buildRustCrate` nor an attribute that `mkDerivation` or
  # its phases use, and a name that a shell can export.
  isEnvironmentVariable =
    name:
    !(builtins.elem name buildRustCrateArguments)
    && !(builtins.elem name derivationAttributes)
    && !(builtins.elem name [
      # Of `buildRustCrate`, too, but `env` accepts them.
      "buildTargets"
      "checkOnly"
      "crateBenches"
      "crateExamples"
      "description"
      "homepage"
      "license"
      "plugin"
      "readme"
      "repository"
      "rustdocOf"
      "testKinds"
      # Of `mkDerivation`.
      "allowSubstitutes"
      "allowedReferences"
      "allowedRequisites"
      "disallowedReferences"
      "disallowedRequisites"
      "enableParallelBuilding"
      "env"
      "exportReferencesGraph"
      "hardeningDisable"
      "hardeningEnable"
      "impureEnvVars"
      "out"
      "preferLocalBuild"
      "requiredSystemFeatures"
      "separateDebugInfo"
      "shellHook"
      "sourceRoot"
      "srcs"
      "strictDeps"
      "unpackCmd"
    ])
    &&
      builtins.match "(pre|post)[A-Z].*|dont[A-Z].*|do[A-Z].*|deps[A-Z].*|propagated[A-Z].*|outputHash.*|strip[A-Z].*|(configure|make|patch|build|check|install|cmake|meson)Flags(Array)?|.*Inputs|.*Phases?|__.*" name
      == null
    && builtins.match "[A-Za-z_][A-Za-z0-9_]*" name != null;

  # A `[lints]` table of Cargo.toml: lints by tool, each a level or
  # `{ level; priority; }`.
  lintsTableType =
    let
      level = types.enum [
        "allow"
        "warn"
        "force-warn"
        "deny"
        "forbid"
      ];
    in
    types.attrsOf (
      types.attrsOf (
        types.either level (
          types.submodule {
            options = {
              level = mkOption {
                type = level;
                description = "The level of the lint.";
              };
              priority = mkOption {
                type = types.int;
                default = 0;
                description = "Lints with a lower priority come first, so that the others override them.";
              };
            };
          }
        )
      )
    );

  # The tools of the `[lints]` of Cargo.toml whose lints cargo passes to
  # `rustc` (it passes those of `rustdoc` to rustdoc only).
  rustcLintTools = [
    "rust"
    "clippy"
  ];

  # Settings that change how a crate is compiled: the attributes that are
  # passed on to `buildRustCrate`, and how they are combined.
  buildOptions = {
    extraRustcOpts = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = ''
        Extra options for `rustc` when compiling the crate. Appended to the
        options of the cargo profile, `.cargo/config.toml` and the other
        layers that apply to the crate, so that the more specific ones come
        later.
      '';
    };
    extraRustcOptsForBuildRs = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Extra options for `rustc` when compiling the build script. Appended.";
    };
    extraLinkFlags = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Extra flags for the linker. Appended.";
    };
    buildInputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = ''
        Libraries to link against, e.g. `[ pkgs.openssl ]`. Appended. Take
        them from the `pkgs` module argument, the package set the crate is
        built with (the build platform's for build scripts' dependencies and
        proc-macros when cross-compiling).
      '';
    };
    nativeBuildInputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = "Tools that run during the build, e.g. `[ pkgs.pkg-config ]`. Appended.";
    };
    propagatedBuildInputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = "Inputs that crates depending on this one get, too. Appended.";
    };
    patches = mkOption {
      type = types.listOf (types.either types.path types.package);
      default = [ ];
      description = "Patches to apply to the crate's source. Appended.";
    };
    env = mkOption {
      type = types.attrsOf (
        types.oneOf [
          types.str
          types.path
          types.package
          types.int
          types.bool
        ]
      );
      default = { };
      description = ''
        Environment variables for compiling the crate, including its build
        script, as attributes of its derivation (they replace attributes of
        the same name, and crate overrides can replace them). Merged by
        name; different values of a variable in the layers that apply to a
        crate are a conflict unless a priority (`lib.mkDefault`,
        `lib.mkForce`) decides. Names of `buildRustCrate` arguments, e.g.
        `src`, and of attributes of the derivation, e.g. `name`, are errors.
      '';
    };
    capLints = mkOption {
      type = types.nullOr (
        types.enum [
          "allow"
          "warn"
          "deny"
          "forbid"
        ]
      );
      default = null;
      description = ''
        `rustc --cap-lints`: the highest level that lints of this crate can
        have. `null` leaves it to `buildRustCrate` ("allow" without `lints`).
        Different values in the layers that apply to a crate are a conflict
        unless a priority (`lib.mkDefault`, `lib.mkForce`) decides.
      '';
    };
    lints = mkOption {
      type = types.nullOr (types.either (types.enum [ "cargo" ]) lintsTableType);
      default = null;
      example = lib.literalExpression ''
        {
          rust.unsafe_code = "forbid";
          clippy.all = { level = "warn"; priority = -1; };
        }
      '';
      description = ''
        The lints of the crate, passed to `buildRustCrate`'s `lints`, which
        turns them into `rustc` flags as cargo does. `"cargo"`: the `[lints]`
        table of the crate's Cargo.toml (`lints.workspace = true` resolved),
        which the generator writes into Cargo.nix for local crates; its
        `rust` and `clippy` lints, as cargo passes only these to `rustc`.
        A table: these lints, in the structure of `[lints]`. `null`: none,
        as in crate2nix 0.15 (cargo's `[lints]` are ignored).

        With lints and `capLints` left at `null`, `buildRustCrate` doesn't
        cap them: `deny` lints fail the build. Tables of several layers
        merge by tool and lint; a table and `"cargo"` are a conflict unless
        a priority (`lib.mkDefault`, `lib.mkForce`) decides. Needs a
        `buildRustCrate` that knows `lints` (crate2nix's, or nixpkgs' since
        it got it).
      '';
    };
    src = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = ''
        Replaces the crate's source, e.g. a `lib.fileset.toSource` with
        more files for its tests (under `test.build`). Different values in
        the layers that apply to a crate are a conflict unless a priority
        (`lib.mkDefault`, `lib.mkForce`) decides.
      '';
    };
    workspaceMember = mkOption {
      type = types.nullOr (types.either types.str (types.enum [ true ]));
      default = null;
      description = ''
        Directory of the crate inside `src`, passed to `buildRustCrate` as
        `workspace_member`. Use a relative path, e.g. `"crates/my-crate"`,
        or `"."` for the root. With `true`, use the local crate's path
        relative to the generated Cargo.nix. This lets `localCrates.src`
        supply a whole workspace, including files shared between crates.
        `null` leaves the usual source handling in place.
      '';
    };
    preConfigure = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands before the build script runs. Concatenated.";
    };
    postConfigure = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands after the build script ran. Concatenated.";
    };
    preBuild = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands before the crate is compiled. Concatenated.";
    };
    postBuild = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands after the crate is compiled. Concatenated.";
    };
    postInstall = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands after the crate is installed. Concatenated.";
    };
    overrideBuildRustCrateArgs = mkOption {
      type = types.coercedTo (types.functionTo types.raw) lib.toList (
        types.listOf (types.functionTo types.raw)
      );
      default = [ ];
      description = ''
        Escape hatch: functions from the `buildRustCrate` arguments of the
        crate to the attributes to replace, like a crate override. Called
        after all other settings, in the order of the layers. Changes made
        here are not checked by crate2nix. They don't see the config's
        `buildInputs`, `nativeBuildInputs`, `extraRustcOpts` and
        `extraRustcOptsForBuildRs`, which are passed as arguments of
        `buildRustCrate`.
      '';
    };
  };

  # The options of a layer: `allCrates`, `localCrates`, `dependencyCrates`
  # or `crates.<key>`.
  # `crateKey` adds the options that only make sense for named crates.
  layerOptions =
    {
      crateKey ? false,
    }:
    buildOptions
    // lib.optionalAttrs crateKey {
      dropDependencies = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Build the crate without its dependencies and build dependencies,
          e.g. a workspace-hack crate of cargo-hakari: the features of the
          other crates stay the ones resolved with its dependencies.
        '';
      };
      skipNestedCrates = mkOption {
        type = types.nullOr types.bool;
        default = null;
        description = ''
          Whether the directories of the local crates nested in the
          directory of this local crate are left out of its source, see
          the `skipNestedCrates` option of the whole build, which applies
          if this is `null` (the default). `false` gives the crate its
          whole directory, e.g. for a crate that reads files of nested crates.
        '';
      };
    }
    // {
      # Settings for the crate where it is built to run during the build: as
      # a build dependency, a proc-macro or a dependency of one of them.
      # Merged with the settings for both roles. A nested set of options
      # rather than a submodule, so that the definitions of each option stay
      # reachable for merging them per crate.
      buildPlatform = buildOptions // {
        devInputs = devInputsOptions;
      };
      # Settings for the crate where it is built for the target, i.e. isn't
      # built to run during the build: the counterpart of `buildPlatform`.
      targetPlatform = buildOptions // {
        devInputs = devInputsOptions;
      };
      test = {
        # Settings for compiling the crate in the test graph only (the test
        # builds of `runTests` and `testBuildOnly`), never for `build`. Merged
        # with the other settings; no `buildPlatform` or `targetPlatform` of
        # its own.
        build = buildOptions;
        # How the compiled tests run, which never recompiles them.
        run = testRunOption;
        manifestDirInStore = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Whether the tests of a local crate are compiled with
            `CARGO_MANIFEST_DIR` set to the crate's directory in its source
            in the Nix store (after its build script ran, which sees the
            build directory as with cargo), so that
            `env!("CARGO_MANIFEST_DIR")` names a directory that exists when
            the tests run, in another derivation. With `false`, it is the
            build directory of the test build, as in crate2nix 0.15, e.g.
            for a macro that reads files that the build creates there.
            Only for workspace members and other local crates whose tests
            are built; doesn't change any other build.
          '';
        };
        engine = mkOption {
          type = types.enum testEngines;
          default = "libtest";
          description = ''
            What runs the tests in the checks `tests` and `testTargets` and in
            `runTests`: `"libtest"` runs each test executable once, like
            `cargo test`; `"nextest"` runs them with
            [cargo-nextest](https://nexte.st), which starts a process for
            each test and runs the tests of all executables in parallel. The
            test executables are the same, so switching compiles nothing
            again. The doctests always run with rustdoc, and an integration
            test with `harness = false` runs as a program, as with
            `"libtest"`. `test.run.<kind>.<target>.engine` chooses another
            one for a target.
          '';
        };
        # The settings of cargo-nextest, for `engine = "nextest"`.
        nextest = nextestOptions;
        # What the `testGroups` check runs in derivations of their own.
        groups = testGroupsOption;
      };
      # The examples of the crate, if it is a workspace member
      # (`examplesBuild` and the `examples` check).
      example = {
        # Settings for compiling the crate's examples only (`examplesBuild`
        # and the `examples` check), never for `build`, the tests or the
        # dependencies. Merged with the other settings; no `buildPlatform`
        # or `targetPlatform` of its own.
        build = buildOptions;
        targets = targetsOption "example";
      };
      # The benchmarks of the crate, if it is a workspace member
      # (`benchesBuild` and the `benches` check).
      bench = {
        # As `example.build`, for compiling the benchmarks.
        build = buildOptions;
        targets = targetsOption "bench";
        # How the `benches` check runs the benchmarks.
        run = benchRunOption;
      };
      # How the crate is documented with rustdoc (`doc` and
      # `docWithDependencies` of the workspace members, the `docs` check).
      # Nested options, merged per crate like the settings; not in
      # `buildPlatform`, `targetPlatform` or `test.build`.
      doc = docOptions;
      # What the crate adds to the `devInputs` of Cargo.nix, for dev shells,
      # besides the inputs and variables it is built with. Nested options,
      # merged per crate like the settings, also in `buildPlatform` and
      # `targetPlatform`. They never change a build.
      devInputs = devInputsOptions;
      # The checks of the crate, if it is a workspace member: derivations of
      # their own (`workspaceMembers.<name>.checks.<check>` and
      # `cargoNix.checks`), never part of `build`. Nested options, merged
      # per crate like the settings.
      checks = checkOptions;
    };

  # The examples (`kind = "example"`) or benchmarks (`"bench"`) by target
  # name, `example.targets.<name>` and `bench.targets.<name>`.
  targetsOption =
    kind:
    let
      what = if kind == "example" then "example" else "benchmark";
      attribute = if kind == "example" then "examplesBuild" else "benchesBuild";
      check = if kind == "example" then "examples" else "benches";
    in
    mkOption {
      type = types.attrsOf (
        types.submodule {
          options.enable = mkOption {
            type = types.bool;
            default = true;
            description = ''
              Whether the ${what} is built, by `${attribute}` and the
              `${check}` check.
            '';
          };
        }
      );
      default = { };
      description = ''
        The ${what}s of the crate, by target name, as `cargo metadata` lists
        them (`[[${kind}]]` or the file name in `${check}/`). A name that the
        crate doesn't have is an error in `crates.<key>`.
      '';
    };

  # The options of how the `benches` check runs a benchmark, at
  # `bench.run."*"` (all of them) and `bench.run.<name>`, which wins
  # (`env`) or comes last (the others).
  benchRunOptions = {
    inputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = ''
        Packages for running the benchmarks: inputs of the derivation of the
        `benches` check, so setup hooks apply to all of them. Appended.
      '';
    };
    env = mkOption {
      inherit (runOptions.env) type;
      default = { };
      description = ''
        Environment variables for running the benchmarks. Merged by name;
        the more specific setting wins.
      '';
    };
    flags = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = ''
        Arguments for the benchmark executables, e.g. `[ "--skip" "huge" ]`.
        Appended.
      '';
    };
    preRun = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands before each benchmark runs. Concatenated.";
    };
    postRun = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands after each benchmark ran. Concatenated.";
    };
  };

  benchRunOption = mkOption {
    type = types.attrsOf (types.submodule { options = benchRunOptions; });
    default = { };
    description = ''
      How the `benches` check runs the benchmarks: `"*"` for all of them, or
      by target name. They run once, without arguments but the `flags`, so
      that libtest and criterion run each benchmark once in test mode. There
      is no `enable`: to leave a benchmark out, use
      `bench.targets.<name>.enable = false`.
    '';
  };

  # The options of `devInputs`.
  devInputsOptions = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether the inputs and environment variables of the crate are part
        of `devInputs`, the input for dev shells, see
        https://nix-community.github.io/crate2nix/30_building/60_dev_shell/.
        With `false`, the crate's `devInputs.inputs` and `devInputs.env`
        don't count, either. Different values in the layers that apply to a
        crate are a conflict unless a priority (`lib.mkDefault`,
        `lib.mkForce`) decides.
      '';
    };
    inputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      example = lib.literalExpression "[ pkgs.postgresql ]";
      description = ''
        More packages for `devInputs`, that the build of the crate doesn't
        get. Appended.
      '';
    };
    env = mkOption {
      type = types.attrsOf (types.nullOr buildOptions.env.type.nestedTypes.elemType);
      default = { };
      example = {
        DATABASE_URL = "postgres://localhost/my_server";
        SQLX_OFFLINE = null;
      };
      description = ''
        Environment variables for `devInputs`: they win over the variables
        that the crate is built with (its `env` and its crate override).
        `null` leaves the crate's variable out. Two crates that need
        different values of a variable are an error; setting it in
        `allCrates.devInputs.env` decides for all of them. Merged by name;
        different values in the layers that apply to a crate are a conflict
        unless a priority (`lib.mkDefault`, `lib.mkForce`) decides.
      '';
    };
  };

  # The options of `doc`.
  docOptions = {
    rustdocFlags = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "--document-private-items" ];
      description = ''
        Flags for `rustdoc` when documenting the crate, e.g.
        `[ "--document-private-items" ]`: in `doc` and `docWithDependencies`
        of the workspace members and in `allWorkspaceMembersDoc` (also for
        the dependencies that they document) and in the `docs` check.
        After the crate's lints and the `rustdocflags` of
        `.cargo/config.toml`, so that they win; in the check, before
        `checks.docs.args`. Not for the documentation tests
        (`test.run.doc."*".flags`). Appended.
      '';
    };
    includeInDependents = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether the crate is documented in the `docWithDependencies` of the
        workspace members that depend on it and in `allWorkspaceMembersDoc`,
        e.g. `false` for a dependency whose docs don't build; links to it
        don't resolve then. A member's own `doc` and `docWithDependencies`,
        and `allWorkspaceMembersDoc`, always document it. Different
        values in the layers that apply to a crate are a conflict unless a
        priority (`lib.mkDefault`, `lib.mkForce`) decides.
      '';
    };
    features = mkOption {
      type = docFeaturesType;
      default = "build";
      example = [
        "default"
        "serde"
      ];
      description = ''
        The features that a workspace member is documented with (in `doc`,
        `docWithDependencies` and the `docs` check): `"build"`, those of
        `build` (`rootFeatures`), like `cargo doc`; `"all"`, all features of
        the member, like `cargo doc --all-features`; or a list of features,
        like `cargo doc --no-default-features --features ...`, with
        `"default"` for the default features, as in `rootFeatures`. Other
        features than `build`'s resolve the features of the member's crate
        graph once more, as for the tests: the dependencies whose features
        change are built again for the docs, and `docWithDependencies`
        documents them with these features. With `featureUnification =
        "metadata"`, only `"build"` works. `allWorkspaceMembersDoc` resolves
        the features once for all members, each with its `doc.features`,
        like `cargo doc --workspace`. Only for workspace members: in
        `dependencyCrates`, or for a crate that isn't a member, it has no
        effect, with a warning. Different values in the layers that apply to
        a crate are a conflict unless a priority (`lib.mkDefault`,
        `lib.mkForce`) decides.
      '';
    };
  };

  # `"build"`, `"all"` or a list of features. One value: unlike lists of
  # other options, two lists of features in different layers are a
  # conflict, not concatenated.
  docFeaturesType = lib.mkOptionType {
    name = "docFeatures";
    description = "\"build\", \"all\" or list of strings";
    descriptionClass = "noun";
    check =
      value:
      builtins.elem value [
        "build"
        "all"
      ]
      || builtins.isList value && builtins.all builtins.isString value;
    merge = lib.mergeEqualOption;
  };

  # The options of how tests run, at `test.run."*"`, `test.run.<kind>."*"`
  # and `test.run.<kind>.<target>`. Where several apply to a target, the
  # more specific one wins (`enable`, `engine`, the variables of `env`) or comes
  # last (`flags`, `inputs`, `preRun`, `postRun`).
  runOptions = {
    enable = mkOption {
      type = types.nullOr types.bool;
      default = null;
      description = ''
        Whether the tests run. The most specific setting that isn't `null`
        decides; with none, the tests of the kinds that the check runs do
        (`tests`: `lib`, `bins` and `integration`; `doctests`: `doc`).
      '';
    };
    inputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = ''
        Packages for running the tests, e.g. `[ pkgs.postgresql
        pkgs.postgresqlTestHook ]`: inputs of the derivation that runs
        them, so setup hooks apply to all its tests. Those that run in
        `preCheck` and `postCheck` see the `env` of the tests. Appended.
      '';
    };
    env = mkOption {
      type = types.attrsOf (
        types.oneOf [
          types.str
          types.path
          types.package
          types.int
          types.bool
        ]
      );
      default = { };
      description = ''
        Environment variables for running the tests. Merged by name; the
        more specific setting wins, different values in the layers that
        apply to a crate are a conflict unless a priority decides. The
        `preCheck` and `postCheck` hooks of `inputs`, which run once for
        all tests, see the variables (except `PATH`) of all targets that
        run; where these have different values, that of `test.run."*"`, if
        any.
      '';
    };
    flags = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = ''
        Arguments for the test executables, e.g. `[ "--skip" "slow" ]`
        (for the doctests: `rustdoc --test-args`). Appended.
      '';
    };
    preRun = mkOption {
      type = types.lines;
      default = "";
      description = ''
        Shell commands before each test executable runs, after the
        `preCheck` hooks of `inputs`. Concatenated.
      '';
    };
    postRun = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands after each test executable ran. Concatenated.";
    };
    engine = mkOption {
      type = types.nullOr (types.enum testEngines);
      default = null;
      description = ''
        What runs the tests, instead of `test.engine` (`null`): e.g.
        `"libtest"` for a target whose tests share something in one process,
        as cargo-nextest starts a process for each test. Not for the
        doctests, which always run with rustdoc. The most specific setting
        that isn't `null` decides. For an integration test with `harness =
        false`, only `"nextest"` for the target itself counts, e.g. if it
        uses libtest-mimic: other programs don't tell cargo-nextest their
        tests. If it lists none, that is an error.
      '';
    };
    runner = mkOption {
      type = types.nullOr (
        lib.mkOptionType {
          name = "runner";
          description = "function that returns a derivation";
          check = builtins.isFunction;
          merge = lib.mergeOneOption;
        }
      );
      default = null;
      description = ''
        Only for a single target of the kinds `lib`, `bins` or `integration`
        (`test.run.<kind>.<target>.runner`): a function that returns the
        derivation that runs the target, e.g. a NixOS VM test, instead of the
        `tests` check. Its argument has `runScript` (a program that runs the
        test as the `tests` check does: in a writable copy of `src`, with the
        target's `env`, `flags`, `preRun`, `postRun` and `inputs`, but without
        the setup hooks of `inputs`), `name` (for the derivation), `testName`
        and `kind` (as in `test.run`), `src`, `build` (the crate's build),
        `testBinaries` (the test build), `pkgs` and `defaultRunner` (the
        derivation that runs the target as the `tests` check does). Take it as
        `{ runScript, ... }:`, it may get more attributes. The target then
        isn't part of `tests`; it is the check `testTargets.<kind>.<target>`
        (`<member>-test-<kind>-<target>` in `checks` of Cargo.nix), if `tests`
        or `testTargets` is enabled. Only one definition, unless a priority
        decides.
      '';
    };
  };

  runOptionsType = types.submodule { options = runOptions; };

  testEngines = [
    "libtest"
    "nextest"
  ];

  # A value of `test.nextest.config`: what TOML can express, and packages and
  # paths, which become store paths. Attribute sets merge, lists concatenate.
  tomlType =
    let
      value =
        types.oneOf [
          types.bool
          types.int
          types.float
          types.str
          types.path
          types.package
          table
          (types.listOf value)
        ]
        // {
          description = "TOML value";
        };
      # Not a derivation, which is a file or a string: as a table, it would
      # merge with other tables, which would then be lost.
      table = types.addCheck (types.attrsOf value) (v: !(lib.isDerivation v));
    in
    table // { description = "TOML table"; };

  # The options of `test.nextest`.
  nextestOptions = {
    package = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = ''
        The cargo-nextest that runs the tests; `null` is `cargo-nextest` of the
        package set that the tests are built for.
      '';
    };
    config = mkOption {
      type = types.either types.path tomlType;
      default = { };
      example = {
        profile.default = {
          retries = 2;
          slow-timeout = {
            period = "60s";
            terminate-after = 2;
          };
        };
      };
      description = ''
        The [configuration of
        cargo-nextest](https://nexte.st/docs/configuration/): a file, e.g.
        `./.config/nextest.toml`, or its content as an attribute set, which
        merges with that of other layers. Lists are concatenated, that of the
        more specific layer first, as the first matching one of `overrides`,
        and of the wrapper scripts in `scripts`, decides for cargo-nextest.
        Without it, cargo-nextest reads `.config/nextest.toml` in the crate's
        directory, if there is one.
      '';
    };
    profile = mkOption {
      type = types.str;
      default = "default";
      description = "The profile of cargo-nextest (`--profile`), not of cargo.";
    };
  };

  # The options of `test.groups.<name>`.
  testGroupOptions = {
    filter = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "binary_id(my_server::api)";
      description = ''
        The tests of the group, as a
        [filterset](https://nexte.st/docs/filtersets/) of cargo-nextest. The
        group `rest` has none: it is all tests that no other group selects.
      '';
    };
    partitions = mkOption {
      type = types.ints.positive;
      default = 1;
      description = ''
        Into how many derivations to divide the tests of the group, e.g. to
        run them on several machines: with `4`, `<name>-1` to `<name>-4`
        instead of `<name>`.
      '';
    };
    inherit (runOptions) inputs env;
    preRun = mkOption {
      type = types.lines;
      default = "";
      description = ''
        Shell commands before the tests of the group, after the `preCheck`
        hooks of `inputs`: once for the whole group. The tests see the
        variables that it exports, unless an `env` sets them. Concatenated.
      '';
    };
    postRun = mkOption {
      type = types.lines;
      default = "";
      description = ''
        Shell commands after the tests of the group, if they passed.
        Concatenated.
      '';
    };
  };

  testGroupsOption = mkOption {
    # The module system merges the definitions of a submodule's options from
    # the last to the first: reversed, `preRun` and `inputs` are in the order
    # of the layers. (In `test.run`, two nested submodules cancel out.)
    type =
      let
        groups = types.attrsOf (types.submodule { options = testGroupOptions; });
      in
      groups
      // {
        merge = loc: defs: groups.merge loc (lib.reverseList defs);
        # Otherwise the module system makes the type again, without `merge`.
        getSubModules = null;
      };
    default = { };
    example = {
      db.filter = "test(/^db::/)";
      rest.partitions = 2;
    };
    description = ''
      Groups of tests for the `testGroups` check (`checks.testGroups.enable`),
      each with `inputs`, `env` and commands of its own, on top of those of
      `test.run`. The group `rest`, all tests that no other group selects, is
      always there and can have settings, too. A test may only be in one
      group: otherwise the check `testGroupsDisjoint` fails. The groups except
      `rest` can only be set in `crates.<key>`, as a group that selects no test
      fails.
    '';
  };

  # The kinds of tests in `test.run.<kind>`, with the kinds of `tests.json`.
  runKinds = {
    lib = "lib";
    bins = "bin";
    integration = "test";
    doc = "doc";
  };

  testRunOption = mkOption {
    type = types.submodule {
      options = {
        "*" = mkOption {
          type = runOptionsType;
          default = { };
          description = "How all tests of the crate run.";
        };
      }
      // lib.mapAttrs (
        kind: _:
        mkOption {
          type = types.attrsOf runOptionsType;
          default = { };
          description = ''
            How the `${kind}` tests run: `"*"` for all of them, or by target
            name, as in `tests.json`.
          '';
        }
      ) runKinds;
    };
    default = { };
    description = ''
      How the compiled tests run, in the checks `tests` and `doctests`; never
      recompiles them. Priorities belong on single options
      (`test.run."*".flags = lib.mkDefault [ ... ]`): as for submodules, a
      priority on a block (`test.run = lib.mkDefault { ... }`, or on a
      target) applies to the whole block, which a definition with a higher
      priority replaces.
    '';
  };

  # The options of each check in `checks`.
  checkOptions = lib.mapAttrs (
    name: description:
    {
      enable = mkOption {
        type = types.nullOr types.bool;
        default = null;
        description = ''
          Whether the crate, if it is a workspace member, has the `${name}`
          check: ${description} `null` (the default) is the same as `false`.
          Different values in the layers that apply to a crate are a conflict
          unless a priority (`lib.mkDefault`, `lib.mkForce`) decides.
        '';
      };
    }
    // (extraCheckOptions.${name} or { })
  ) checkDescriptions;

  # The options of checks beyond `enable`.
  extraCheckOptions = {
    docs.args = mkOption {
      type = types.listOf types.str;
      default = [ "-Dwarnings" ];
      description = ''
        The arguments for `rustdoc` in the `docs` check, e.g.
        `[ "-Dwarnings" "-Wrustdoc::missing_crate_level_docs" ]`, after the
        crate's lints, `rustdocflags` of `.cargo/config.toml` and
        `doc.rustdocFlags`, so that they override them. A definition
        replaces the default; several definitions are concatenated.
      '';
    };
    clippy.args = mkOption {
      type = types.listOf types.str;
      default = [ "-Dwarnings" ];
      description = ''
        The arguments for `clippy-driver`, e.g. `[ "-Dwarnings" "-Wclippy::pedantic" ]`,
        after the crate's other `rustc` flags and lints, so that they
        override them. A definition
        replaces the default; several definitions are concatenated.
      '';
    };
    clippy.tests = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether, with `enable`, the crate also has the `clippyTests` check,
        like `cargo clippy --tests`: it compiles the unit tests of the
        library and of the binaries and the integration tests once more with
        `clippy-driver`, with the `args`, against the same dependencies as
        the `tests` check (with the dev-dependencies, in the test profile).
        Like `clippy`, it only checks them, without code generation, if
        the `buildRustCrate` supports it (`checkOnly`).
        Together, `clippy` and `clippyTests` lint the targets of
        `cargo clippy --all-targets` except for build scripts, examples and
        benchmarks, which they don't lint.
      '';
    };
  };

  # The built-in checks and what they do.
  checkDescriptions = {
    tests = ''
      it runs all its test executables (the unit tests of the library and
      of the binaries, and the integration tests) in one derivation, in its
      `checkPhase` (setup hooks such as `postgresqlTestHook` work).
    '';
    doctests = ''
      it runs the documentation tests of its library (`rustdoc --test`),
      unless the library has `doctest = false`, in the same way. Needs
      crate2nix's `buildRustCrate` (`buildRustCrateForPkgs` of crate2nix's
      `tools.nix` or flake); with another one, evaluating the check is an
      error that says how to switch. With `tests`, both share one test
      build.
    '';
    clippy = ''
      it compiles the crate's library and binaries once more with
      `clippy-driver` in place of `rustc` (like `cargo clippy`), with its
      lints uncapped and the `args`, against the same dependencies as
      `build`; a lint at level `deny` fails the check, never `build`.
      Needs crate2nix's `buildRustCrate`. With another Rust toolchain, override its
      `clippy` together with `rustc`, so that clippy-driver matches the
      dependencies. With `tests`, the test targets get a check of their
      own, `clippyTests`.
    '';
    fmt = ''
      it runs `rustfmt --check` on the crate's sources, like
      `cargo fmt --check`: the root files of all its targets (the library,
      the binaries, the build script, the integration tests, the examples
      and the benchmarks), with the modules they declare. Needs a Cargo.nix
      generated by crate2nix 0.16.0 or later. A file that isn't formatted
      fails the check, never `build`. `rustfmt` is that of `toolchain`, or
      nixpkgs'.
    '';
    examples = ''
      it builds the crate's examples, like `cargo build --examples`: the
      derivation `examplesBuild` of the member. Needs crate2nix's
      `buildRustCrate`; with a Cargo.nix generated by a crate2nix before
      0.16.0, which doesn't record the examples, it builds none, with a
      warning.
    '';
    benches = ''
      it builds the crate's benchmarks (`benchesBuild`) and runs each once
      without measuring, like `cargo test --bench '*'`, with `bench.run`.
      Needs crate2nix's `buildRustCrate`. Only if the build platform can
      run them, like `tests`.
    '';
    docs = ''
      it documents the crate with `rustdoc` as its `doc` attribute does
      (like `cargo doc --no-deps`), with `doc.features`,
      `doc.rustdocFlags` and the `args`, and its lints never capped, so
      that with the default `args` (`-Dwarnings`) a warning of rustdoc,
      e.g. a broken intra-doc link, fails the check, never `build`. Not
      the documentation tests, see `doctests`. Needs crate2nix's
      `buildRustCrate`.
    '';
    testTargets = ''
      each of its test targets runs in a derivation of its own, as the
      `tests` check runs it (the unit tests of the library and of each
      binary, and each integration test), with the same test build:
      `checks.testTargets.<kind>.<target>` of the member, with the kinds
      of `test.run` (`lib`, `bins`, `integration`), and
      `<member>-test-<kind>-<target>` in `checks` of Cargo.nix. Targets
      that `test.run` disables have none. Usually instead of `tests`, which
      runs them all once more. Needs a Cargo.nix generated by crate2nix
      0.16.0 or later.
    '';
    testGroups = ''
      each group of tests in `test.groups`, and `rest`, all tests that no
      group selects, runs in a derivation of its own, with the same test
      build: `checks.testGroups.<group>` of the member and
      `<member>-test-group-<group>` in `checks` of Cargo.nix. Needs
      `test.engine = "nextest"`. Without the doctests, see `doctests`.
      Usually instead of `tests`, which runs them all once more. With two or
      more groups besides `rest`, also `checks.testGroupsDisjoint`, which
      lists the tests of each group and fails if one is in several of them.
    '';
  };

  # The module that declares the options of a layer.
  layerModule = args: {
    _file = "crate2nix's options of crate2nixConfig layers";
    options = layerOptions args;
    # Unknown names are collected rather than rejected by the module system,
    # see `rejectedHints`.
    # `anything`, so that unknown names under the same name (e.g. `test`)
    # from several modules merge and are reported as unknown, too.
    config._module.freeformType = types.lazyAttrsOf types.anything;
  };

  /*
    The type of a layer (`allCrates`, `localCrates`, `crates.<key>`): a
    module of the layer's options, kept unmerged (with the priorities and
    files of its definitions) so that the layers that apply to a crate can
    be merged per crate, see `resolve`.
  */
  layerType = args: types.deferredModuleWith { staticModules = [ (layerModule args) ]; };
in
rec {
  inherit isEnvironmentVariable;

  /*
    The version of this library's interface to Cargo.nix (`resolve`,
    `evaluate`, `argumentsModule`, ...). A Cargo.nix generated for a base
    config takes the library from crate2nix and checks this version, so
    that a library it can't use fails with a clear error. Increase it with
    incompatible changes, together with the check in Cargo.nix.tera.
  */
  interfaceVersion = 1;

  # The module that declares the options of `crate2nixConfig`.
  optionsModule = {
    options = {
      allCrates = mkOption {
        type = layerType { };
        default = { };
        description = ''
          Settings for every crate: workspace members and dependencies.
          Merged per crate with the other layers that apply to it.
        '';
      };
      localCrates = mkOption {
        type = layerType { };
        default = { };
        description = ''
          Settings for the crates of the workspace: its members and path
          dependencies.
        '';
      };
      dependencyCrates = mkOption {
        type = layerType { };
        default = { };
        description = ''
          Settings for every crate that isn't local: the dependencies from
          crates.io, other registries and git repositories. Together with
          `localCrates`, it covers every crate once.
        '';
      };
      crates = mkOption {
        type = types.attrsOf (layerType {
          crateKey = true;
        });
        default = { };
        description = ''
          Settings for the crates with a name, `crates.<name>`, or one version,
          `crates."<name>@<version>"`, in cargo's package-id syntax: the
          version can be partial, e.g. `"ring@0.17"`.
        '';
      };
      warnings = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Warnings to print when the config is used.";
      };
      toolchain = toolchainOptions;
      rustProject = rustProjectOptions;
    }
    // argumentOptions;
  };

  # The options of `rustProject`, for `rustProjectJson` of Cargo.nix.
  rustProjectOptions = {
    check = mkOption {
      type = types.nullOr (types.enum [ "cargo" ]);
      default = "cargo";
      description = ''
        The commands in `rustProjectJson` for checking a workspace member
        when you save a file, and for *Run* and *Run Test* in the editor:
        `"cargo"` runs `cargo check`, `cargo run` and `cargo test` with the
        `cargo` and `rustc` of the Nix build, `null` leaves them out.
      '';
    };
    sysrootSrc = mkOption {
      type = types.nullOr types.path;
      default = null;
      example = lib.literalExpression "\"\${rust-src}/lib/rustlib/src/rust/library\"";
      description = ''
        The source of the standard library for `rustProjectJson`: the
        directory with `core` and `std`. `null` takes the toolchain's
        `rust-src` or, for a `rustc` of nixpkgs, that of nixpkgs.
      '';
    };
  };

  # The options of `toolchain`.
  toolchainOptions = {
    package = mkOption {
      # A plain package gets an error that says what to write.
      type = types.nullOr (types.either types.package (types.functionTo types.package));
      default = null;
      apply =
        package:
        if package == null || lib.isFunction package then
          package
        else
          throw ''
            crate2nix: toolchain.package in crate2nixConfig must be a function from a package set to the toolchain, e.g.
              toolchain.package = p: p.rust-bin.nightly.latest.default;
            crate2nix calls it with the right package set, also when cross-compiling.'';
      example = lib.literalExpression "p: p.rust-bin.nightly.latest.default";
      description = ''
        The Rust toolchain to build the crates with: a function from a
        package set to a package with `rustc` and `cargo` (and
        `clippy-driver` for the clippy checks) that runs on the host
        platform of the package set and compiles for its target platform.
        crate2nix calls it with the right package set when
        cross-compiling. By default, what the other options of `toolchain`
        choose, or else the toolchain of `buildRustCrateForPkgs`.
      '';
    };
    file = mkOption {
      type = types.nullOr types.path;
      default = null;
      example = lib.literalExpression "./rust-toolchain.toml";
      description = ''
        The `rust-toolchain.toml` of the toolchain. It comes from
        `rustOverlay` or `fenix`, or else from `pkgs.rust-bin`, the overlay
        of rust-overlay. With fenix, set `sha256`, too, and list the
        targets in the file to cross-compile.
      '';
    };
    rustOverlay = mkOption {
      type = types.nullOr types.raw;
      default = null;
      example = lib.literalExpression "inputs.rust-overlay";
      description = ''
        rust-overlay's flake, to get the toolchain from it: that of `file`,
        or else the latest stable one. The overlay doesn't have to be in
        `pkgs`.
      '';
    };
    fenix = mkOption {
      type = types.nullOr types.raw;
      default = null;
      example = lib.literalExpression "inputs.fenix";
      description = ''
        fenix's flake, to get the toolchain from it: that of `file`, or
        else the latest stable one.
      '';
    };
    sha256 = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        The hash of the toolchain of `file`, which fenix needs
        (`fromToolchainFile`). Only for `fenix` with `file`.
      '';
    };
  };

  /*
    The function from a package set to the toolchain that the options of
    `toolchain` choose, or null.
  */
  toolchainFunction =
    toolchain:
    let
      inherit (toolchain)
        package
        file
        rustOverlay
        fenix
        sha256
        ;
      fromRustBin =
        rustBin:
        if file != null then rustBin.fromRustupToolchainFile file else rustBin.stable.latest.default;
      fromFenix =
        p:
        let
          packages = fenix.packages.${p.stdenv.hostPlatform.system};
          target = p.stdenv.targetPlatform.rust.rustcTarget;
          isCross = target != p.stdenv.hostPlatform.rust.rustcTarget;
          # Without the target, the first crate would fail with "can't find
          # crate for `std`". (A file without `.toml` may be no TOML.)
          lacksTarget =
            isCross
            && lib.hasSuffix ".toml" (toString file)
            && !(builtins.elem target ((builtins.fromTOML (builtins.readFile file)).toolchain.targets or [ ]));
        in
        if file != null && sha256 == null then
          throw ''
            crate2nix: toolchain.fenix with toolchain.file in crate2nixConfig needs the hash of the toolchain. Set
              toolchain.sha256 = lib.fakeHash;
            and replace it by the hash that the error then shows.''
        else if file != null && lacksTarget then
          throw ''
            crate2nix: to compile for ${target} with toolchain.fenix, add the target to ${baseNameOf file} and update toolchain.sha256:
              targets = [ "${target}" ]''
        else if file != null then
          packages.fromToolchainFile { inherit file sha256; }
        else if !isCross then
          packages.stable.defaultToolchain
        else
          packages.combine [
            packages.stable.defaultToolchain
            packages.targets.${target}.stable.rust-std
          ];
    in
    if package != null then
      package
    else if rustOverlay != null && fenix != null then
      throw "crate2nix: crate2nixConfig sets both toolchain.rustOverlay and toolchain.fenix. Set one of them, or the other one to `lib.mkForce null`."
    else if sha256 != null && (fenix == null || file == null) then
      throw "crate2nix: toolchain.sha256 in crate2nixConfig is only for toolchain.fenix with toolchain.file. Remove it."
    else if rustOverlay != null && !(rustOverlay ? lib.mkRustBin) then
      throw "crate2nix: toolchain.rustOverlay in crate2nixConfig must be the flake of rust-overlay, e.g. `inputs.rust-overlay`, not its overlay."
    else if fenix != null && !(fenix ? packages) then
      throw "crate2nix: toolchain.fenix in crate2nixConfig must be the flake of fenix, e.g. `inputs.fenix`, not its packages."
    else if rustOverlay != null then
      p: fromRustBin (rustOverlay.lib.mkRustBin { } p)
    else if fenix != null then
      fromFenix
    else if file != null then
      p:
      fromRustBin (
        p.rust-bin or (throw ''
          crate2nix: toolchain.file in crate2nixConfig needs a source for the toolchain. Set
            toolchain.rustOverlay = inputs.rust-overlay;
          or toolchain.fenix = inputs.fenix; or use a nixpkgs with the overlay of rust-overlay.'')
      )
    else
      null;

  /*
    `config.buildRustCrateForPkgs`, with the toolchain of
    `config.toolchain`, if any.

    The toolchain is that of `pkgs.pkgsBuildHost`: it runs on the build
    platform, also when cross-compiling, and proc-macros and build
    dependencies use that of a native build.
  */
  buildRustCrateForPkgsWithToolchain =
    config:
    let
      toolchain = toolchainFunction config.toolchain;
    in
    if toolchain == null then
      config.buildRustCrateForPkgs
    else
      pkgs:
      let
        buildRustCrate = config.buildRustCrateForPkgs pkgs;
        rust = toolchain pkgs.pkgsBuildHost;
      in
      if !(builtins.isAttrs buildRustCrate && buildRustCrate ? override) then
        throw "crate2nix: `toolchain` in crate2nixConfig needs a `buildRustCrate` with `.override`, like `pkgs.buildRustCrate`. Set the toolchain in your `buildRustCrateForPkgs` instead."
      else
        buildRustCrate.override (
          {
            rustc = rust;
            cargo = rust;
          }
          # Not in older nixpkgs.
          // lib.optionalAttrs (lib.functionArgs buildRustCrate.override ? clippy) { clippy = rust; }
        );

  /*
    The settings of the whole build. Some are also arguments of Cargo.nix
    with the same names and meanings (`rootFeatures`, `targetFeatures`,
    `extraTargetFlags`, `buildRustCrateForPkgs`, `defaultCrateOverrides`).
    Their values come from `argumentsModule`: the argument if it is passed,
    which beats every module, else what the modules set, else the default
    that Cargo.nix (or JSON mode) gives.
  */
  argumentOptions = {
    rootFeatures = mkOption {
      type = types.listOf types.str;
      defaultText = lib.literalExpression ''[ "default" ]'';
      description = ''
        The features to enable for the root crate or the workspace members,
        like `cargo build --features`. "default" enables their default
        features.
      '';
    };
    featureUnification = mkOption {
      type = types.enum [
        "package"
        "workspace"
        "metadata"
      ];
      defaultText = lib.literalExpression "\"package\"";
      description = ''
        How the features of dependencies are unified between workspace
        members: "package" (the default) separately for each workspace
        member's build, like `cargo build -p <member>`; "workspace" across
        all workspace members, so that their builds share one build of each
        dependency (and their test builds another one), like cargo's
        `resolver.feature-unification = "workspace"`; "metadata" as cargo
        resolved them when Cargo.nix was generated, for all members,
        platforms and test builds (`rootFeatures` must then be left at its
        default; pass features to `crate2nix generate` instead).
      '';
    };
    resolverVersion = mkOption {
      type = types.enum [
        "1"
        "2"
        "3"
      ];
      defaultText = lib.literalMD "from `Cargo.toml`: `resolver`, else implied by the edition";
      description = ''
        Cargo's feature resolver version; the default is read from
        Cargo.toml (`resolver`, else implied by the edition). "2" and "3"
        resolve the features of build dependencies, proc-macros and their
        dependencies separately from those of the crates built for the
        target, "1" merges them.
      '';
    };
    cargoProfile = mkOption {
      type = types.nullOr types.str;
      defaultText = lib.literalExpression "null";
      description = ''
        The cargo profile to build with, like `cargo build --profile`, e.g.
        "release", "dev" or a custom profile from Cargo.toml. If null (the
        default), "release" or "dev" depending on the deprecated `release`
        argument of Cargo.nix. See
        https://nix-community.github.io/crate2nix/32_configuring/60_profiles/
      '';
    };
    testCargoProfile = mkOption {
      type = types.nullOr types.str;
      defaultText = lib.literalExpression "null";
      description = ''
        The cargo profile to build the tests with (`runTests`,
        `testBuildOnly` and the test checks), like `cargo test --profile`:
        "test" (or "dev", which tests use as "test") for unoptimized tests
        with debug assertions, like `cargo test`, "release" like
        `cargo test --release`, or a custom profile from Cargo.toml. If null
        (the default), the profile of `cargoProfile`. Choosing one applies
        the profiles to the test builds like `cargoProfile` (see
        `applyCargoProfiles`). See
        https://nix-community.github.io/crate2nix/32_configuring/60_profiles/#the-profile-of-the-tests
      '';
    };
    benchCargoProfile = mkOption {
      type = types.nullOr types.str;
      defaultText = lib.literalExpression "\"bench\"";
      description = ''
        The cargo profile to build the benchmarks with (`benchesBuild` and
        the `benches` check), like `cargo bench --profile`: "bench" (the
        default, derived from "release"), like `cargo bench`, or another
        profile, e.g. a custom one from Cargo.toml. If null, the profile of
        `cargoProfile`, as `build` is built. A profile that isn't null applies
        the profiles to the benchmarks like `cargoProfile` (see
        `applyCargoProfiles`). See
        https://nix-community.github.io/crate2nix/32_configuring/60_profiles/#the-profile-of-the-benchmarks
      '';
    };
    cargoProfiles = mkOption {
      type = types.attrsOf types.anything;
      defaultText = lib.literalExpression "{ }";
      description = ''
        Changes to the profiles of Cargo.toml, with the structure of its
        `[profile]` table, e.g. `{ release.debug = 1; }`. Merged over the
        profiles from Cargo.toml one setting at a time. The definitions of
        several modules are merged.
      '';
    };
    applyCargoProfiles = mkOption {
      type = types.nullOr types.bool;
      defaultText = lib.literalExpression "null";
      description = ''
        Whether to build with the settings of the cargo profile: `null` (the
        default) applies the profile if `cargoProfile`, `cargoProfiles`, the
        `[profile.*]` settings of `dotCargoConfig` or
        `.override { cargoProfile = ...; }` of a build ask for it (to the test
        builds also if `testCargoProfile` does), and
        otherwise builds like crate2nix without profile support (only the
        `release` argument of Cargo.nix matters). `true` and `false` turn it
        on and off. See
        https://nix-community.github.io/crate2nix/32_configuring/60_profiles/#applycargoprofiles
      '';
    };
    cargoProfileDefaults = mkOption {
      type = types.bool;
      defaultText = lib.literalExpression "false";
      description = ''
        Whether profiles start with cargo's built-in defaults (16 codegen
        units, `-C embed-bitcode=no` without LTO, `-C strip=debuginfo`
        without debug info, explicit `debug-assertions` and
        `overflow-checks`, ...), like with cargo. If false (the default),
        only the settings that the profile sets (and the `debug-assertions`
        and `overflow-checks` of `dev` or `release`) turn into flags and
        `buildRustCrate`'s defaults apply to the others. See
        https://nix-community.github.io/crate2nix/32_configuring/60_profiles/#cargoprofiledefaults
      '';
    };
    targetFeatures = mkOption {
      type = types.listOf types.str;
      defaultText = lib.literalExpression "[ ]";
      description = "Elements for the `-C target-feature=` argument of `rustc` (prefixed with `+`).";
    };
    extraTargetFlags = mkOption {
      type = types.attrsOf types.anything;
      defaultText = lib.literalExpression "{ }";
      description = "Additional target attributes for conditional dependencies, e.g. `{ tracing_unstable = true; }`.";
    };
    dotCargoConfig = mkOption {
      type = types.nullOr (types.either types.bool (types.attrsOf types.anything));
      defaultText = lib.literalExpression "null";
      description = ''
        Whether to apply the settings of `.cargo/config.toml` that affect
        how crates are built (rustflags, [env], [profile.*]): `true` reads
        the files in the workspace root and its parent directories when
        evaluating, an attribute set gives the settings instead, `false`
        does not apply them. `null` (the default) does not apply them
        either, but warns if they exist. See
        https://nix-community.github.io/crate2nix/32_configuring/70_cargo_config/
      '';
    };
    localCratesSrc = mkOption {
      type = types.raw;
      defaultText = lib.literalMD "the directories next to `Cargo.nix`";
      description = ''
        Where the sources of local crates (workspace members and path
        dependencies) come from: a function from the crate's directory
        relative to the directory of Cargo.nix, e.g. "/crates/foo" ("" for
        that directory), to its source. By default, the directories next to
        Cargo.nix. See
        https://nix-community.github.io/crate2nix/32_configuring/50_source_filtering/
      '';
    };
    localCratesFileset = mkOption {
      type = types.nullOr types.raw;
      defaultText = lib.literalExpression "null";
      description = ''
        Which files of a local crate are part of its source: a function from
        an attribute set with information about the crate (`src`, the result
        of `localCratesSrc`, `relativePath`, `packageId`, `crateName`,
        `version`, `features`, ...) to a `lib.fileset`. `null` (the default)
        cleans the sources with `internal.sourceFilter` instead, which
        selects the same files as `defaultLocalCratesFileset` but also works
        for sources in the store.
      '';
    };
    skipNestedCrates = mkOption {
      type = types.bool;
      defaultText = lib.literalExpression "false";
      description = ''
        Whether to exclude the directories of nested local crates from a
        crate's source. Only crates that crate2nix builds from their own
        sources count (`nestedCrates` in Cargo.nix). The base config "0.16"
        enables this. If a crate reads files of a nested crate, e.g. with
        `include_str!` or in its build script, set
        `crates.<name>.skipNestedCrates = false` for the parent crate. See
        https://nix-community.github.io/crate2nix/32_configuring/50_source_filtering/#nested-crates
      '';
    };
    buildRustCrateForPkgs = mkOption {
      type = types.raw;
      defaultText = lib.literalExpression "pkgs: pkgs.buildRustCrate";
      description = ''
        A function from a package set to the `buildRustCrate` to build
        crates with. The base config "0.16" chooses crate2nix's
        `buildRustCrate`, unless `Cargo.nix` embeds crate2nix's library,
        which doesn't include it. The `toolchain` options change the Rust
        toolchain of the `buildRustCrate` chosen here.
      '';
    };
    defaultCrateOverrides = mkOption {
      type = types.raw;
      defaultText = lib.literalExpression "pkgs.defaultCrateOverrides";
      description = ''
        The crate overrides of `buildRustCrate`. Setting it replaces
        nixpkgs' `pkgs.defaultCrateOverrides`; extend them with
        `pkgs.defaultCrateOverrides // { … }`.
      '';
    };
  };

  /*
    `overridden`, the attributes that a crate override or crate2nixConfig
    replaces in the `buildRustCrate` arguments `attrs` of a crate, with
    `workspace_member = null` if they replace the `src` of a crate whose
    directory in its source Cargo.nix records as `workspace_member` (a git
    crate) without setting `workspace_member`: `buildRustCrate` then searches
    the new `src` for the crate, e.g. for `src = "${attrs.src}/lib1"`.
  */
  searchCrateInNewSrc =
    attrs: overridden:
    if
      (attrs.workspace_member or null) != null && overridden ? src && !(overridden ? workspace_member)
    then
      overridden // { workspace_member = null; }
    else
      overridden;

  /*
    Whether `crateOverrides` are nixpkgs' `defaultCrateOverrides` of
    `pkgs`, as `callPackage` passes them, also when the package set is
    spliced (cross-compiling with nixpkgs up to 25.05). Wrapped, so that
    `==` compares the sets by identity first instead of forcing every
    override.
  */
  isNixpkgsDefaultCrateOverrides =
    pkgs: crateOverrides:
    {
      o = crateOverrides;
    } == {
      o = pkgs.defaultCrateOverrides;
    }
    || (
      pkgs ? __splicedPackages.defaultCrateOverrides
      && { o = crateOverrides; } == { o = pkgs.__splicedPackages.defaultCrateOverrides; }
    );

  /*
    The module that defines the options for the whole build
    (`argumentOptions`) from `values`, the arguments of Cargo.nix and the
    defaults of the others: with priority 10 (stronger than `lib.mkForce`)
    for those in `passed` (the arguments that the caller passed), so that
    they beat the modules, otherwise as option defaults
    (`lib.mkOptionDefault`), so that any module beats them.
  */
  argumentsModule =
    { values, passed }:
    {
      _file = "the arguments of Cargo.nix";
      config = lib.mapAttrs (
        name: value: if passed.${name} or false then lib.mkOverride 10 value else lib.mkOptionDefault value
      ) (builtins.intersectAttrs argumentOptions values);
    };

  /*
    The arguments of Cargo.nix with the values of the evaluated config
    `config`, for those that are options. `buildRustCrateForPkgs` builds
    with the `toolchain` of the config.
  */
  argumentValues =
    config:
    builtins.intersectAttrs argumentOptions config
    // {
      buildRustCrateForPkgs = buildRustCrateForPkgsWithToolchain config;
    };

  # The priority of the settings of the base configs.
  baseConfigPriority = 1200;

  /*
    The settings of the base configs that `baseConfig` chooses, by name.
    Defined with priority 1200: they beat the defaults of the arguments of
    Cargo.nix (`lib.mkOptionDefault`, 1500), and any definition in a module
    beats them, also with `lib.mkDefault` (1000).

    A base config doesn't change once it is released: new defaults go into
    a base config with a new name.
  */
  baseConfigs =
    { format }:
    let
      base = lib.mkOverride baseConfigPriority;
      # Settings that only the generated Cargo.nix can apply: JSON mode has
      # no profiles and no checks, and cargo resolved its features for the
      # whole workspace already. Wrapped in `mkIf` rather than left out, so
      # that the names of the settings don't depend on the config.
      forCargoNix = lib.mkIf (format == "nix");
    in
    {
      "0.16" = {
        # Build with the cargo profile and cargo's defaults for it, and
        # with the settings of .cargo/config.toml, like cargo.
        applyCargoProfiles = forCargoNix (base true);
        cargoProfileDefaults = forCargoNix (base true);
        # Tests in the `test` profile, as `cargo test` builds them, whatever
        # profile the crates are built with.
        testCargoProfile = forCargoNix (base "test");
        dotCargoConfig = base true;
        # Avoid copying nested local crates into the parent crate's source.
        skipNestedCrates = base true;
        # One feature resolution for all workspace members, which also lets
        # them share one evaluation of their dependencies. The same as
        # "package" for a single package.
        featureUnification = forCargoNix (base "workspace");
        # Warnings of the workspace's own crates show in the build log.
        localCrates.capLints = base "warn";
        # With the lints of their Cargo.toml, as cargo builds them (capped
        # at "warn" above: lints don't fail the build).
        localCrates.lints = base "cargo";
        # The tests of the workspace members, as a check of their own.
        localCrates.checks.tests.enable = forCargoNix (base true);
        # crate2nix's `buildRustCrate`, with more features and fixes than
        # nixpkgs'. A Cargo.nix that embeds the library doesn't have it.
        buildRustCrateForPkgs = forCargoNix (
          lib.mkIf (crate2nixBuildRustCrateForPkgs != null) (base crate2nixBuildRustCrateForPkgs)
        );
      };
    };

  # The names of the base configs.
  baseConfigNames = builtins.attrNames (baseConfigs {
    format = "nix";
  });

  # The module with the `baseConfig` option and the settings it chooses.
  baseConfigModule =
    { config, ... }:
    {
      _file = "crate2nix's base configs";
      options.baseConfig = mkOption {
        # "0.16-workspace" is an undocumented alias of "0.16", for configs
        # written for development versions before 0.16. The description, which
        # errors show, leaves it out.
        type =
          let
            names = types.enum baseConfigNames;
          in
          types.nullOr (
            types.coercedTo (types.enum [ "0.16-workspace" ]) (_: "0.16") names
            // {
              inherit (names) description;
            }
          );
        default = null;
        description = ''
          Pre-configured defaults, by the crate2nix release that introduced
          them, e.g. "0.16". `null` keeps the defaults of crate2nix 0.15.
          Every setting can still be changed by a module, and arguments
          passed to Cargo.nix win. In JSON mode, a base config leaves out
          the settings that JSON mode can't apply.
        '';
      };
      options.format = mkOption {
        type = types.enum [
          "nix"
          "json"
        ];
        default = "nix";
        internal = true;
        description = ''
          Where the config is used: the generated Cargo.nix ("nix") or JSON
          mode ("json"), like `crate2nix generate --format`. Set by them,
          for the base configs.
        '';
      };
      config = lib.mkMerge (
        lib.mapAttrsToList (name: settings: lib.mkIf (config.baseConfig == name) settings) (baseConfigs {
          inherit (config) format;
        })
      );
    };

  /*
    Evaluates `modules` (a list of modules) with `lib.evalModules`, with the
    package set `pkgs` as the module argument `pkgs`.
  */
  evaluate =
    { modules, pkgs }:
    lib.evalModules {
      modules = [
        optionsModule
        baseConfigModule
        { _module.args.pkgs = lib.mkDefault pkgs; }
      ]
      ++ modules;
    };

  /*
    `devInputs` of Cargo.nix and JSON mode, for the `inputsFrom` of a dev
    shell: a `mkShell` derivation with the inputs and the environment
    variables of `crates`, and the toolchain they are built with.

    * `crates`: the crates, not empty, as `{ crate; attrs; ... }`:
      * `crate`: `{ crateName; version; ... }`,
      * `attrs`: its arguments for `buildRustCrate` without crate2nixConfig,
      * `configuredAttrs`: these with crate2nixConfig applied, but without
        its lists that are passed as arguments (`argumentListsFor`),
      * `config`: what `devInputsFor` returns for it, or null without a
        crate2nixConfig,
      * `crateOverrides`: the crate overrides,
      * `forBuildPlatform`: whether it is built to run during the build,
      * `usesBuildPackages`: whether it is built with `pkgs.buildPackages`.
    * `buildRustCrate`: that of `pkgs`, for the toolchain.

    `inputsFrom` hands on the inputs of a derivation, but none of its
    variables, so a setup hook sets them. It leaves variables alone that are
    set already, so those of the user's `mkShell` win. The derivation also
    has them itself, as attributes.
  */
  devInputs =
    {
      pkgs,
      name,
      crates,
      buildRustCrate,
    }:
    let
      # As `mkDerivation` turns attributes into variables.
      envString =
        value:
        if builtins.isBool value then
          lib.optionalString value "1"
        else if builtins.isPath value then
          "${value}"
        else if builtins.isList value then
          lib.concatMapStringsSep " " envString value
        else
          toString value;

      collect =
        crate:
        let
          inherit (crate) configuredAttrs;
          config =
            if crate.config != null then
              crate.config
            else
              {
                settings = { };
                devInputs = lib.mapAttrs (_: option: option.default) devInputsOptions;
              };
          inherit (config) settings devInputs;
          override = (crate.crateOverrides.${crate.crate.crateName} or (_: { })) configuredAttrs;
          attrs = configuredAttrs // override;
          # In place of the splicing of `mkDerivation`, for the inputs of
          # the crates built with `pkgs.buildPackages`: the shell would take
          # them for another platform.
          spliced =
            splice: input: if crate.usesBuildPackages then input.__spliced.${splice} or input else input;
          inputs = splice: lists: map (spliced splice) (builtins.filter (i: i != null) (lib.flatten lists));
          # The attributes that a crate override or `overrideBuildRustCrateArgs`
          # adds, and `env` (of crate2nixConfig, or an attribute `env`).
          added = lib.filterAttrs (n: _: !(crate.attrs ? ${n}) && isEnvironmentVariable n) attrs;
          variables = lib.filterAttrs (n: value: value != null && isEnvironmentVariable n) (
            builtins.intersectAttrs (settings.env or { }) attrs // added // attrs.env or { }
          );
          definedBy =
            var:
            # An override can also return the attributes that it gets.
            if
              override ? ${var} && override.${var} != configuredAttrs.${var} or null
              || override ? env.${var} && override.env.${var} != configuredAttrs.env.${var} or null
            then
              "its crate override"
            else if settings ? env.${var} && !(configuredAttrs ? env.${var}) then
              config.definedBy var
            else
              "its `overrideBuildRustCrateArgs`";
        in
        {
          nativeBuildInputs = inputs "buildHost" [
            (attrs.nativeBuildInputs or [ ])
            (settings.nativeBuildInputs or [ ])
          ];
          buildInputs = inputs "hostTarget" [
            (attrs.buildInputs or [ ])
            (settings.buildInputs or [ ])
            (attrs.propagatedBuildInputs or [ ])
          ];
          env =
            lib.mapAttrs (var: value: {
              value = envString value;
              definedBy = definedBy var;
            }) (removeAttrs variables (builtins.attrNames devInputs.env))
            // lib.mapAttrs (var: value: {
              value = envString value;
              definedBy = config.devInputsDefinedBy var;
            }) (lib.filterAttrs (_: value: value != null) devInputs.env);
          label = "`${crate.crate.crateName}@${crate.crate.version}`${lib.optionalString crate.forBuildPlatform " (as built for the build platform)"}";
          inherit (crate) usesBuildPackages;
          inherit (devInputs) enable inputs;
        };

      collected = builtins.filter (c: c.enable) (map collect crates);
      forShell = builtins.filter (c: !c.usesBuildPackages) collected;
      forBuild = builtins.filter (c: c.usesBuildPackages) collected;

      # The variables, by name: a list of `{ label; value; definedBy; }`.
      definitions = lib.zipAttrs (
        map (c: lib.mapAttrs (_: v: v // { inherit (c) label; }) c.env) collected
      );
      conflicts = lib.filterAttrs (
        _: defs: lib.any (d: d.value != (builtins.head defs).value) defs
      ) definitions;
      conflictMessage =
        var: defs:
        let
          # One crate for each value.
          byValue = lib.foldl' (
            acc: d: if lib.any (o: o.value == d.value) acc then acc else acc ++ [ d ]
          ) [ ] defs;
        in
        "\n  * ${var}:"
        + lib.concatMapStrings (
          d: "\n      ${builtins.toJSON d.value} for ${d.label}, set by ${d.definedBy}"
        ) byValue;
      firstConflict = builtins.head (builtins.attrNames conflicts);
      env =
        if conflicts == { } then
          lib.mapAttrs (_: defs: (builtins.head defs).value) definitions
        else
          throw (
            "crate2nix: the crates of `${name}` set environment variables to different values:"
            + lib.concatStrings (lib.mapAttrsToList conflictMessage conflicts)
            + "\nChoose the value for the dev shell in crate2nixConfig, for all crates:\n"
            + "  allCrates.devInputs.env.${firstConflict} = <value>;\n"
            + "or leave out that of a crate:\n"
            + "  crates.<name>.devInputs.env.${firstConflict} = null;"
          );
      envHook = pkgs.buildPackages.makeSetupHook { name = "crate2nix-dev-inputs-env-hook"; } (
        pkgs.buildPackages.writeText "crate2nix-dev-inputs-env-hook.sh" (
          lib.concatStrings (
            lib.mapAttrsToList (var: value: ''
              if [ -z "''${${var}+x}" ]; then
                export ${var}=${lib.escapeShellArg value}
              fi
            '') env
          )
        )
      );

      # What `buildRustCrate` adds to each crate: rustc, cargo and the C
      # compiler (and jq, which only its builder needs). Read from a crate
      # with a name that has no crate override.
      builder = buildRustCrate (
        removeAttrs (builtins.head crates).attrs [
          "buildInputs"
          "nativeBuildInputs"
          "propagatedBuildInputs"
        ]
        // {
          crateName = "crate2nix-dev-inputs";
          dependencies = [ ];
          buildDependencies = [ ];
        }
      );
      toolchain = builtins.filter (input: (input.pname or null) != "jq") (
        builder.nativeBuildInputs or [ ]
      );
    in
    pkgs.mkShell (
      {
        inherit name env;
        nativeBuildInputs =
          lib.optional (env != { }) envHook
          ++ lib.unique (
            toolchain
            ++ lib.concatMap (c: c.nativeBuildInputs) collected
            ++ lib.concatMap (c: c.buildInputs) forBuild
            ++ lib.concatMap (c: c.inputs) forBuild
          );
        buildInputs = lib.unique (
          (builder.buildInputs or [ ])
          ++ lib.concatMap (c: c.buildInputs) forShell
          ++ lib.concatMap (c: c.inputs) forShell
        );
      }
      # The C compiler for the build scripts, if one enters this shell itself:
      # `inputsFrom` doesn't take it over.
      // lib.optionalAttrs (forBuild != [ ]) { depsBuildBuild = builder.depsBuildBuild or [ ]; }
    );

  # `[ major minor patch pre ]` of a (partial) version, `null` for missing
  # parts, or null if it isn't a version.
  parseVersion =
    version:
    let
      m = builtins.match "([0-9]+)(\\.([0-9]+))?(\\.([0-9]+))?(-([^+]*))?(\\+.*)?" version;
    in
    if m == null then
      null
    else
      [
        (builtins.elemAt m 0)
        (builtins.elemAt m 2)
        (builtins.elemAt m 4)
        (builtins.elemAt m 6)
      ];

  /*
    Whether the version `version` of a crate matches the (partial) version
    `spec` of a package id, like cargo matches `ring@0.17`: every part of
    `spec` is equal to that of `version`.
  */
  versionMatches =
    spec: version:
    let
      s = parseVersion spec;
      v = parseVersion version;
    in
    s != null
    && v != null
    && lib.all (i: builtins.elemAt s i == null || builtins.elemAt s i == builtins.elemAt v i) [
      0
      1
      2
      3
    ];

  # `{ name; version; }` of a key of `crates` (`version` null for `<name>`).
  parseKey =
    key:
    let
      m = builtins.match "([^@:]+)(@(.*))?" key;
    in
    if m == null then
      throw "crate2nix: `crates.\"${key}\"` is not a valid key: use `<name>` or `\"<name>@<version>\"`, as in `cargo pkgid`."
    else
      {
        name = builtins.head m;
        version = builtins.elemAt m 2;
      };

  # The keys of `crates` that apply to the crate `crate` (its `crateName` and
  # `version`), least specific first.
  matchingKeys =
    keysByName: crate:
    let
      keys = keysByName.${crate.crateName} or [ ];
      matching = builtins.filter (k: k.version == null || versionMatches k.version crate.version) keys;
      specificity =
        k: if k.version == null then 0 else lib.length (lib.filter (p: p != null) (parseVersion k.version));
    in
    lib.sort (a: b: specificity a < specificity b) matching;

  /*
    Checks the keys of `config.crates` against `crates`, the crates of
    Cargo.nix (all of them, not only those of a graph). Returns the list of
    errors.
  */
  keyErrors =
    { config, crates }:
    let
      allCrates = builtins.attrValues crates;
      versionsByName = lib.mapAttrs (_: cs: map (c: c.version) cs) (
        lib.groupBy (c: c.crateName) allCrates
      );
      names = builtins.attrNames versionsByName;
      similar = name: lib.take 3 (builtins.filter (n: lib.strings.levenshteinAtMost 2 n name) names);
      errorFor =
        key:
        let
          parsed = parseKey key;
          versions = versionsByName.${parsed.name} or null;
          suggestions = similar parsed.name;
        in
        if builtins.match "[^:/@]+:[^:/@]+" key != null then
          "`crates.\"${key}\"`: use `@` between name and version, e.g. `crates.\"${
            lib.replaceStrings [ ":" ] [ "@" ] key
          }\"`."
        else if versions == null then
          "`crates.\"${key}\"`: there is no crate `${parsed.name}` in Cargo.nix."
          +
            lib.optionalString (suggestions != [ ])
              " Did you mean ${lib.concatMapStringsSep ", " (n: "`${n}`") suggestions}?"
        else if parsed.version == null then
          null
        else if parseVersion parsed.version == null then
          "`crates.\"${key}\"`: `${parsed.version}` is not a version."
        else if !(lib.any (versionMatches parsed.version) versions) then
          "`crates.\"${key}\"`: no version of `${parsed.name}` in Cargo.nix matches `${parsed.version}`, it has ${lib.concatStringsSep ", " versions}."
        else
          null;
    in
    builtins.filter (e: e != null) (map errorFor (builtins.attrNames config.crates));

  # The flags in `opts` that belong in a cargo profile, not in
  # `extraRustcOpts`.
  profileFlags =
    opts:
    let
      line = " " + lib.concatStringsSep " " opts;
    in
    lib.optional (builtins.match ".*( -C ?| --codegen )opt-level=.*" line != null) "opt-level"
    ++ lib.optional (
      builtins.match ".*( -C ?| --codegen )codegen-units=.*" line != null
    ) "codegen-units";

  # Flags specific to a CPU, which reach the crates built for the build
  # platform, too.
  hasTargetSpecificFlags =
    opts:
    builtins.match ".*( -C ?| --codegen )target-(cpu|feature)=.*" (" " + lib.concatStringsSep " " opts)
    != null;

  /*
    Evaluates one layer (`allCrates`, `localCrates`, `dependencyCrates`,
    `crates.<key>`) on its
    own, with the package set `pkgs` as the module argument `pkgs`.
  */
  evaluateLayer =
    pkgs: layer:
    lib.evalModules {
      modules = [
        layer
        { _module.args.pkgs = lib.mkDefault pkgs; }
      ];
    };

  # The names of the settings that change how a crate is compiled.
  settingNames = builtins.attrNames buildOptions ++ [
    "dropDependencies"
    "skipNestedCrates"
  ];

  # Whether an evaluated option has a definition, other than its default.
  isSet = option: option.highestPrio or 1500 < 1500;

  # Whether a module of the user defines it, not only a base config.
  isSetByUser = option: option.highestPrio or 1500 < baseConfigPriority;

  # `value`, or `default` if evaluating it fails (as far as `tryEval`
  # catches it). For looking for settings without effect in a single layer,
  # which isn't the place to fail: `resolve` merges the layers, where a more
  # specific one can resolve a conflict, and reports the errors.
  valueOr =
    default: value:
    let
      evaluated = builtins.tryEval value;
    in
    if evaluated.success then evaluated.value else default;

  /*
    The checks and the test runs that an evaluated layer asks for, beyond the
    defaults and what a base config sets:

    * `paths`: e.g. `[ "checks.clippy" "test.run" ]`.
    * `targets`: the names of the single test targets with settings in
      `test.run`, by kind, e.g. `{ integration = [ "api" ]; lib = [ ]; ... }`.

    Settings with `enable = false` ask for nothing: what they disable
    doesn't run anyway.
  */
  testingAskedFor =
    evaluation:
    let
      # `isDefined name`: whether the user defines the option `name`.
      asksFor =
        options: isDefined: settings:
        settings.enable != false
        && lib.any (name: isDefined name && settings.${name} != options.${name}.default) (
          builtins.attrNames options
        );
      checks = builtins.filter (
        check:
        valueOr false (
          asksFor checkOptions.${check} (
            name: isSetByUser evaluation.options.checks.${check}.${name}
          ) evaluation.config.checks.${check}
        )
      ) (builtins.attrNames checkOptions);
      run = evaluation.config.test.run;
      runSet = isSetByUser evaluation.options.test.run;
      runs = settings: valueOr false (asksFor runOptions (_: true) settings);
      names = lib.mapAttrs (
        kind: _:
        lib.optionals runSet (
          builtins.filter (name: runs run.${kind}.${name}) (valueOr [ ] (builtins.attrNames run.${kind}))
        )
      ) runKinds;
      # The settings of the examples and benchmarks, which only workspace
      # members have, too.
      targetPaths = lib.concatMap (
        kind:
        let
          options = evaluation.options.${kind};
        in
        lib.optional (lib.any (name: isSetByUser options.build.${name}) (
          builtins.filter (name: options.build ? ${name}) settingNames
        )) "${kind}.build"
        ++ lib.optional (isSetByUser options.targets) "${kind}.targets"
        ++ lib.optional (options ? run && isSetByUser options.run) "${kind}.run"
      ) targetKinds;
    in
    {
      paths =
        map (check: "checks.${check}") checks
        ++ lib.optional (
          runSet && (runs run."*" || lib.any (n: n != [ ]) (builtins.attrValues names))
        ) "test.run"
        ++ lib.optional (isSetByUser evaluation.options.test.engine) "test.engine"
        ++ lib.optional (isSetByUser evaluation.options.test.groups) "test.groups"
        ++ lib.optional (lib.any (name: isSetByUser evaluation.options.test.nextest.${name}) (
          builtins.attrNames nextestOptions
        )) "test.nextest"
        ++ targetPaths;
      targets = lib.mapAttrs (_: builtins.filter (name: name != "*")) names;
    };

  # The kinds of the targets of `example` and `bench`.
  targetKinds = [
    "example"
    "bench"
  ];

  /*
    The blocks of an evaluated layer that apply in a variant, as
    `{ name; block; options; }`: the layer's settings, its `buildPlatform` block
    for crates built to run during the build or its `targetPlatform` block for
    all others, its `test.build` block in the test graph.
  */
  blocksOf =
    variant:
    { name, evaluation, ... }:
    let
      options = evaluation.options;
    in
    [
      {
        inherit name options;
        block = "";
      }
    ]
    ++ [
      (
        if variant.forBuildPlatform then
          {
            inherit name;
            block = ".buildPlatform";
            options = options.buildPlatform;
          }
        else
          {
            inherit name;
            block = ".targetPlatform";
            options = options.targetPlatform;
          }
      )
    ]
    ++ lib.optional variant.forTests {
      inherit name;
      block = ".test.build";
      options = options.test.build;
    }
    ++ lib.optional (variant.forTargets != null) {
      inherit name;
      block = ".${variant.forTargets}.build";
      options = options.${variant.forTargets}.build;
    };

  # The `devInputs` blocks of an evaluated layer that apply to a crate in the
  # role `role`, "buildPlatform" or "targetPlatform", like `blocksOf`.
  devInputsBlocksOf =
    role:
    { name, evaluation, ... }:
    [
      {
        inherit name;
        block = ".devInputs";
        options = evaluation.options.devInputs;
      }
      {
        inherit name;
        block = ".${role}.devInputs";
        options = evaluation.options.${role}.devInputs;
      }
    ];

  /*
    Where a definition of a block (see `blocksOf`) comes from, for error
    messages. The files of the definitions in a layer already say "via
    option <layer>" (with nixpkgs' `deferredModule`); otherwise the layer is
    added.
  */
  definitionFile =
    { name, block, ... }:
    file: if lib.hasInfix ", via option " file then file + block else "${file}, ${name}${block}";

  /*
    Merges the settings of `blocks` (see `blocksOf`) with the module system:
    the definitions of each setting, with their priorities, as if they were
    definitions of one option `loc`. Lists concatenate in the order of the
    blocks; different single values are a conflict unless a priority
    (`lib.mkDefault`, `lib.mkForce`) decides. Returns the settings that are
    defined.
  */
  mergeBlocks = mergeOptions settingNames;

  # `mergeBlocks` for the options `names` of the blocks.
  mergeOptions =
    names: loc: blocks:
    lib.listToAttrs (
      lib.concatMap (
        name:
        let
          defined = builtins.filter (b: b.options ? ${name} && isSet b.options.${name}) blocks;
          defs = lib.concatMap (
            b:
            let
              option = b.options.${name};
            in
            map (def: {
              file = definitionFile b def.file;
              value = lib.mkOverride option.highestPrio def.value;
            }) option.definitionsWithLocations
          ) defined;
        in
        lib.optional (defined != [ ]) (
          lib.nameValuePair name
            (lib.modules.mergeDefinitions (loc ++ [ name ]) (builtins.head defined).options.${name}.type defs)
            .mergedValue
        )
      ) names
    );

  # `forTargets`: "example" or "bench" for a workspace member's examples or
  # benchmarks (`examplesBuild`, `benchesBuild`), with `example.build` or
  # `bench.build`.
  variants = {
    normal = {
      forBuildPlatform = false;
      forTests = false;
      forTargets = null;
      loc = [ ];
    };
    buildPlatform = {
      forBuildPlatform = true;
      forTests = false;
      forTargets = null;
      loc = [ "buildPlatform" ];
    };
    tests = {
      forBuildPlatform = false;
      forTests = true;
      forTargets = null;
      loc = [
        "test"
        "build"
      ];
    };
    buildPlatformTests = {
      forBuildPlatform = true;
      forTests = true;
      forTargets = null;
      loc = [
        "buildPlatform"
        "test"
        "build"
      ];
    };
    examples = {
      forBuildPlatform = false;
      forTests = false;
      forTargets = "example";
      loc = [
        "example"
        "build"
      ];
    };
    buildPlatformExamples = {
      forBuildPlatform = true;
      forTests = false;
      forTargets = "example";
      loc = [
        "buildPlatform"
        "example"
        "build"
      ];
    };
    benches = {
      forBuildPlatform = false;
      forTests = false;
      forTargets = "bench";
      loc = [
        "bench"
        "build"
      ];
    };
    buildPlatformBenches = {
      forBuildPlatform = true;
      forTests = false;
      forTargets = "bench";
      loc = [
        "buildPlatform"
        "bench"
        "build"
      ];
    };
  };

  appendedLists = lib.genAttrs [
    "extraRustcOpts"
    "extraRustcOptsForBuildRs"
    "extraLinkFlags"
    "buildInputs"
    "nativeBuildInputs"
    "propagatedBuildInputs"
    "patches"
  ] (_: null);
  # The lists that are also arguments of `buildRustCrate`: passed as
  # arguments (see `apply`), so that crate overrides, which only change the
  # crate's attributes, don't replace them.
  argumentLists = lib.genAttrs [
    "extraRustcOpts"
    "extraRustcOptsForBuildRs"
    "buildInputs"
    "nativeBuildInputs"
  ] (_: null);
  concatenatedHooks = lib.genAttrs [
    "preConfigure"
    "postConfigure"
    "preBuild"
    "postBuild"
    "postInstall"
  ] (_: null);

  /*
    Merged settings (see `mergeBlocks`) split by how they are applied, once
    per crate and variant rather than for every use: `lists` are appended,
    `hooks` concatenated, `env` merged, `single` replaces attributes, and
    `overrides` are called last.
  */
  prepare = settings: {
    inherit settings;
    isEmpty = settings == { };
    lists = builtins.intersectAttrs appendedLists settings;
    hooks = builtins.intersectAttrs concatenatedHooks settings;
    env = settings.env or null;
    # Without the settings defined as `null`, e.g. `src = lib.mkForce null`
    # to undo another layer: they keep the crate's own value.
    single =
      lib.filterAttrs (_: value: value != null) (
        builtins.intersectAttrs {
          capLints = null;
          lints = null;
          src = null;
        } settings
      )
      // lib.optionalAttrs (settings.dropDependencies or false) {
        dependencies = [ ];
        buildDependencies = [ ];
        crateRenames = { };
      };
    overrides = settings.overrideBuildRustCrateArgs or [ ];
  };

  # Forces the merged settings `settings` so that conflicts show up: the
  # single values and the variables of `env`.
  forceSettings =
    settings:
    lib.all (
      name:
      let
        value = settings.${name};
      in
      if name == "env" then
        lib.all (v: builtins.seq v true) (builtins.attrValues value)
      # Each lint and its level, too.
      else if name == "lints" then
        builtins.deepSeq value true
      else
        builtins.seq value true
    ) (builtins.attrNames settings);

  # Forces the merged `test.run` settings `testRun` (see `mergeVariants`)
  # so that conflicts and unknown names show up: everything but the
  # derivations of `inputs`.
  forceTestRun =
    testRun:
    lib.all (
      run:
      lib.all
        (
          options:
          builtins.deepSeq [
            options.enable
            (options.engine or null)
            # A function: only to weak head normal form, for its conflicts.
            (builtins.seq (options.runner or null) null)
            options.flags
            options.preRun
            options.postRun
            (map (v: if lib.isDerivation v then null else v) (builtins.attrValues options.env))
          ] (lib.all (input: builtins.seq input true) options.inputs)
        )
        (
          [ run."*" ]
          ++ lib.concatMap builtins.attrValues (map (kind: run.${kind}) (builtins.attrNames runKinds))
        )
    ) (lib.optional (testRun ? run) testRun.run);

  # Forces the merged `test.groups` settings `groups` so that conflicts and
  # unknown names show up: everything but the derivations of `inputs`.
  forceTestGroups =
    groups:
    lib.all (
      group:
      builtins.deepSeq [
        group.filter
        group.partitions
        group.preRun
        group.postRun
        (map (v: if lib.isDerivation v then null else v) (builtins.attrValues group.env))
      ] (lib.all (input: builtins.seq input true) group.inputs)
    ) (builtins.attrValues groups);

  # Forces the merged `test.nextest` settings `nextest` (see
  # `mergeVariants`) so that conflicts show up: not the package nor the
  # values of `config`.
  forceNextest =
    nextest:
    builtins.deepSeq (nextest.profile or null) (
      builtins.seq (nextest.package or null) (builtins.seq (nextest.config or null) true)
    );

  # Forces the merged `example` or `bench` settings `targetSettings` (see
  # `mergeVariants`) so that conflicts and unknown names show up:
  # everything but the derivations of `inputs`.
  forceTargetSettings =
    targetSettings:
    builtins.deepSeq (targetSettings.targets or { }) (
      lib.all (
        options:
        builtins.deepSeq [
          options.flags
          options.preRun
          options.postRun
          (map (v: if lib.isDerivation v then null else v) (builtins.attrValues options.env))
        ] (lib.all (input: builtins.seq input true) options.inputs)
      ) (builtins.attrValues (targetSettings.run or { }))
    );

  /*
    Resolves the evaluated config for the crates of Cargo.nix:

    * `evaluations`: `{ target; build; }`, the evaluated modules for the
      package set of the target and for that of the build platform (the same
      unless cross-compiling).
    * `crates`: the crates of Cargo.nix by package id.
    * `isCross`: whether the build platform differs from the host platform.
    * `memberTargets`: the workspace members, by package id, with the names
      of the test targets that Cargo.nix records for them, by kind (as in
      `test.run`), for reporting settings of checks and test runs that can't
      apply. `null` doesn't report any (JSON mode has neither).
    * `hasCrateOverride`: whether a crate, by package id, has a crate
      override, which may add files to its source.

    Each layer is evaluated once on its own. A crate's settings merge the
    definitions of the layers that apply to it (see `mergeBlocks`), once per
    variant: crates without a `crates.<key>` of their own share the merged
    defaults of `allCrates` and `localCrates` or `dependencyCrates`, only
    crates with keys get
    merges of their own.

    Returns `{ config; errors; apply; settingsFor; byCrate; layers; touches;
    hasRoleSettings; warnings; }`, where `apply { packageId,
    forBuildPlatform, forTests, usesBuildPackages } attrs` applies the config
    to the `buildRustCrate` arguments `attrs` of a crate: `forBuildPlatform`
    for a crate that runs during the build, `forTests` in the test graph,
    `usesBuildPackages` if it is built with `pkgs.buildPackages`
    (cross-compiling).
  */
  resolve =
    {
      evaluations,
      crates,
      isCross,
      memberTargets ? null,
      hasCrateOverride ? _: false,
    }:
    let
      config = evaluations.target.config;

      # A readable name for each crate, `<name>@<version>`, with the package
      # id if that isn't unique (e.g. the same version from crates.io and
      # git).
      labels =
        let
          nameAndVersion = crate: "${crate.crateName}@${crate.version}";
          counts = lib.mapAttrs (_: builtins.length) (
            lib.groupBy nameAndVersion (builtins.attrValues crates)
          );
        in
        lib.mapAttrs (
          packageId: crate:
          let
            label = nameAndVersion crate;
          in
          if counts.${label} > 1 then "${label} (${packageId})" else label
        ) crates;

      # The layers, each evaluated on its own, for the package set of the
      # target or of the build platform.
      layersFor =
        evaluation:
        let
          # `evalModules` returns `_module` next to `config`, not in it.
          pkgs = evaluation._module.args.pkgs;
          layer = name: {
            inherit name;
            evaluation = evaluateLayer pkgs evaluation.config.${name};
            files = lib.unique evaluation.options.${name}.files;
          };
        in
        {
          allCrates = layer "allCrates";
          localCrates = layer "localCrates";
          dependencyCrates = layer "dependencyCrates";
          crates = lib.mapAttrs (key: module: {
            name = "crates.\"${key}\"";
            evaluation = evaluateLayer pkgs module;
            # The files that define this key.
            files = lib.unique (
              map (def: def.file) (
                builtins.filter (
                  def: builtins.isAttrs def.value && def.value ? ${key}
                ) evaluation.options.crates.definitionsWithLocations
              )
            );
          }) evaluation.config.crates;
        };

      /*
        The merged settings for the layers `layers` (see `layersFor`), per
        variant, computed on first use: the defaults (`allCrates`, and
        `localCrates` for local crates or `dependencyCrates` for the others)
        and those of the crates with keys. The keys of `crates` come from the
        layers, they can depend on the package set.
      */
      settingsTables =
        layers:
        let
          keysByName = lib.groupBy (k: k.name) (
            map (key: parseKey key // { inherit key; }) (builtins.attrNames layers.crates)
          );
          # The keys of `crates` that apply to each crate, only for crates
          # with any.
          keysByPackageId = lib.filterAttrs (_: keys: keys != [ ]) (
            lib.mapAttrs (_: crate: matchingKeys keysByName crate) crates
          );
          # In error messages, the option path is that of the layer (for
          # the defaults) or of the crate, e.g.
          # `crates."foo@1.2.3".buildPlatform.capLints`.
          mergeVariants =
            loc: applying:
            lib.mapAttrs (
              _: variant: prepare (mergeBlocks (loc ++ variant.loc) (lib.concatMap (blocksOf variant) applying))
            ) variants
            // {
              # The settings of each check, e.g. `{ tests.enable = true; }`.
              checks = lib.mapAttrs (
                check: _:
                mergeOptions (builtins.attrNames checkOptions.${check})
                  (
                    loc
                    ++ [
                      "checks"
                      check
                    ]
                  )
                  (
                    map (layer: {
                      inherit (layer) name;
                      block = ".checks.${check}";
                      options = layer.evaluation.options.checks.${check};
                    }) applying
                  )
              ) checkOptions;
              # How the tests run: `{ run = { "*" = ...; lib = ...; ... };
              # manifestDirInStore = ...; engine = ...; groups = ...; }`, without those that
              # no layer sets.
              testRun = mergeOptions [ "run" "manifestDirInStore" "engine" "groups" ] (loc ++ [ "test" ]) (
                map (layer: {
                  inherit (layer) name;
                  block = ".test";
                  options = layer.evaluation.options.test;
                }) applying
              );
              # The settings of cargo-nextest, without those that no layer
              # sets. From the most specific layer on: for cargo-nextest, the
              # first of the matching `overrides` in `config` wins.
              nextest =
                mergeOptions (builtins.attrNames nextestOptions)
                  (
                    loc
                    ++ [
                      "test"
                      "nextest"
                    ]
                  )
                  (
                    map (layer: {
                      inherit (layer) name;
                      block = ".test.nextest";
                      options = layer.evaluation.options.test.nextest;
                    }) (lib.reverseList applying)
                  );
              # The examples and benchmarks: `{ example = { targets = ...; };
              # bench = { targets = ...; run = ...; }; }`, without those
              # that no layer sets.
              targetSettings = lib.genAttrs targetKinds (
                kind:
                mergeOptions
                  (
                    if kind == "bench" then
                      [
                        "targets"
                        "run"
                      ]
                    else
                      [ "targets" ]
                  )
                  (loc ++ [ kind ])
                  (
                    map (layer: {
                      inherit (layer) name;
                      block = ".${kind}";
                      options = layer.evaluation.options.${kind};
                    }) applying
                  )
              );
              # What the crate adds to `devInputs`, without the options that no
              # layer sets, where it is built for the build platform and
              # where not.
              devInputs = lib.genAttrs [ "buildPlatform" "targetPlatform" ] (
                role:
                mergeOptions (builtins.attrNames devInputsOptions) (
                  loc ++ lib.optional (role == "buildPlatform") role ++ [ "devInputs" ]
                ) (lib.concatMap (devInputsBlocksOf role) applying)
              );
              # The layers that apply, for `devInputsFor`.
              layers = applying;
              # How the crate is documented, without the options that no
              # layer sets.
              doc = mergeOptions (builtins.attrNames docOptions) (loc ++ [ "doc" ]) (
                map (layer: {
                  inherit (layer) name;
                  block = ".doc";
                  options = layer.evaluation.options.doc;
                }) applying
              );
            };
          defaultLayers = isLocal: [
            layers.allCrates
            (if isLocal then layers.localCrates else layers.dependencyCrates)
          ];
        in
        {
          defaults = {
            local = mergeVariants [ "localCrates" ] (defaultLayers true);
            other = mergeVariants [ "dependencyCrates" ] (defaultLayers false);
          };
          crates = lib.mapAttrs (
            packageId: keys:
            let
              crate = crates.${packageId};
            in
            mergeVariants [
              "crates"
              labels.${packageId}
            ] (defaultLayers (crate ? localCrate) ++ map (k: layers.crates.${k.key}) keys)
            // {
              # See `targetNamesFor`.
              targetNames = lib.genAttrs targetKinds (
                kind:
                lib.zipAttrs (
                  map (
                    k:
                    let
                      layer = layers.crates.${k.key};
                      config = layer.evaluation.config.${kind};
                      names = valueOr [ ] (
                        builtins.attrNames config.targets
                        ++ lib.optionals (kind == "bench") (builtins.filter (n: n != "*") (builtins.attrNames config.run))
                      );
                    in
                    lib.genAttrs names (_: layer.name)
                  ) keys
                )
              );
              # See `testTargetsFor`.
              testTargets =
                let
                  asked = map (k: {
                    inherit (layers.crates.${k.key}) name;
                    inherit (testingAskedFor layers.crates.${k.key}.evaluation) targets;
                  }) keys;
                in
                lib.mapAttrs (
                  kind: _: lib.zipAttrs (map (a: lib.genAttrs a.targets.${kind} (_: a.name)) asked)
                ) runKinds;
            }
          ) keysByPackageId;
        };

      targetLayers = layersFor evaluations.target;
      tables = {
        target = settingsTables targetLayers;
        build = if isCross then settingsTables (layersFor evaluations.build) else tables.target;
      };

      # The merged settings of a crate in a variant (the name of one of
      # `variants`).
      # The prepared settings (see `prepare`) of a crate in a variant.
      preparedFor =
        {
          packageId,
          variant,
          usesBuildPackages ? false,
        }:
        (entryFor { inherit packageId usesBuildPackages; }).${variant};

      # What `mergeVariants` returns for a crate.
      entryFor =
        { packageId, usesBuildPackages }:
        let
          table = if usesBuildPackages then tables.build else tables.target;
        in
        table.crates.${packageId}
          or table.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};

      # The name of the variant (see `variants`) of a crate.
      variantName =
        {
          forBuildPlatform,
          forTests,
          forTargets ? null,
        }:
        if forTargets == "example" then
          (if forBuildPlatform then "buildPlatformExamples" else "examples")
        else if forTargets == "bench" then
          (if forBuildPlatform then "buildPlatformBenches" else "benches")
        else if forBuildPlatform && forTests then
          "buildPlatformTests"
        else if forBuildPlatform then
          "buildPlatform"
        else if forTests then
          "tests"
        else
          "normal";

      # The merged settings of a crate in a variant.
      settingsFor = args: (preparedFor args).settings;

      # The settings of the checks of the crate `packageId`, with their
      # defaults and `enable` a bool, e.g.
      # `{ tests.enable = true; clippy = { enable = false; args = [ ... ]; }; }`.
      checksFor =
        packageId:
        let
          entry =
            tables.target.crates.${packageId}
              or tables.target.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};
        in
        builtins.seq checked (
          lib.mapAttrs (
            name: options:
            lib.mapAttrs (option: o: entry.checks.${name}.${option} or o.default) options
            // {
              enable = (entry.checks.${name}.enable or null) == true;
            }
          ) checkOptions
        );

      # How the tests of the crate `packageId` run (see `runOptions`):
      # `{ "*" = { enable; inputs; env; flags; preRun; postRun; }; lib =
      # { <target or "*"> = ...; }; bins = ...; integration = ...; doc = ...; }`.
      testRunFor =
        packageId:
        let
          # A proc-macro is built for the build platform, and so are its tests.
          table = if crates.${packageId}.procMacro or false then tables.build else tables.target;
          entry =
            table.crates.${packageId}
              or table.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};
        in
        let
          run =
            entry.testRun.run
              or ({ "*" = lib.mapAttrs (_: o: o.default) runOptions; } // lib.mapAttrs (_: _: { }) runKinds);
          # Where `runner` isn't allowed: for several targets, and for the
          # doctests.
          misplaced =
            lib.optional (run."*".runner or null != null) "test.run.\"*\".runner"
            ++ lib.concatMap (
              kind: lib.optional (run.${kind}."*".runner or null != null) "test.run.${kind}.\"*\".runner"
            ) (builtins.attrNames runKinds)
            ++ lib.mapAttrsToList (target: _: "test.run.doc.${target}.runner") (
              lib.filterAttrs (_: s: s.runner or null != null) (removeAttrs run.doc [ "*" ])
            );
          docEngines = lib.mapAttrsToList (target: _: "test.run.doc.\"${target}\".engine") (
            lib.filterAttrs (_: s: s.engine or null == "nextest") run.doc
          );
        in
        builtins.seq checked (
          if misplaced != [ ] then
            throw "crate2nix: ${lib.concatStringsSep ", " misplaced} of ${packageId} in crate2nixConfig: a runner is only for a single target of the kinds lib, bins or integration, e.g. test.run.integration.<target>.runner"
          else if docEngines != [ ] then
            throw "crate2nix: ${lib.concatStringsSep ", " docEngines} of ${packageId} in crate2nixConfig: cargo-nextest doesn't run doctests, they always run with rustdoc"
          else
            run
        );

      # What runs the tests of the crate `packageId`: `{ engine; nextest = {
      # package; config; profile; }; }`.
      testEngineFor =
        packageId:
        let
          # As in `testRunFor`.
          table = if crates.${packageId}.procMacro or false then tables.build else tables.target;
          entry =
            table.crates.${packageId}
              or table.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};
        in
        builtins.seq checked {
          engine = entry.testRun.engine or "libtest";
          nextest = lib.mapAttrs (name: o: entry.nextest.${name} or o.default) nextestOptions;
        };

      # The groups of tests of the crate `packageId`, for the check
      # `testGroups`: one entry for each derivation, by its name, `{ name =
      # { group; filterset; mayBeEmpty; isRest; isFirst; partition; inputs;
      # env; preRun; postRun; }; }`. `group` is the name without that of the
      # partition, `filterset` is null for all tests, `partition` null or what
      # `--partition` of cargo-nextest takes.
      testGroupsFor =
        packageId:
        let
          # As in `testRunFor`.
          table = if crates.${packageId}.procMacro or false then tables.build else tables.target;
          entry =
            table.crates.${packageId}
              or table.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};
          groups = {
            rest = lib.mapAttrs (_: o: o.default) testGroupOptions;
          }
          // entry.testRun.groups or { };
          named = removeAttrs groups [ "rest" ];
          # A group without any test fails, so one for several crates would
          # fail for each that has no such tests.
          shared =
            lib.concatMap
              (
                layer:
                map (group: {
                  inherit group;
                  inherit (layer) name;
                }) (builtins.filter (n: n != "rest") (builtins.attrNames layer.evaluation.config.test.groups))
              )
              [
                targetLayers.allCrates
                targetLayers.localCrates
                targetLayers.dependencyCrates
              ];
          fail =
            group: what: throw "crate2nix: test.groups.${group} of ${packageId} in crate2nixConfig: ${what}";
          filtersets = lib.mapAttrs (
            name: group:
            if group.filter == null || lib.trim group.filter == "" then
              fail name "a group needs a `filter`, e.g. \"test(/^db::/)\""
            else
              "(${group.filter})"
          ) named;
          derivationsOf =
            name: group:
            let
              names = if group.partitions == 1 then [ name ] else map (i: "${name}-${toString i}") indexes;
              indexes = lib.range 1 group.partitions;
            in
            if builtins.match "[A-Za-z0-9_-]+" name == null then
              fail name "the name of a group may only have letters, digits, `_` and `-`"
            else if name == "rest" && group.filter != null then
              fail name "`rest` is all tests that no other group selects and has no `filter`"
            else
              lib.zipListsWith (
                index: derivation:
                lib.nameValuePair derivation {
                  inherit (group)
                    inputs
                    env
                    preRun
                    postRun
                    ;
                  group = name;
                  isRest = name == "rest";
                  filterset =
                    if name != "rest" then
                      filtersets.${name}
                    else if named == { } then
                      null
                    else
                      "not (${lib.concatStringsSep " or " (builtins.attrValues filtersets)})";
                  # `slice` puts the first test in the first partition, so
                  # only this one shows that the group selects nothing.
                  mayBeEmpty = name == "rest" || index > 1;
                  isFirst = index == 1;
                  partition =
                    if group.partitions == 1 then null else "slice:${toString index}/${toString group.partitions}";
                }
              ) indexes names;
          derivations = lib.concatLists (lib.mapAttrsToList derivationsOf groups);
          duplicates = lib.attrNames (
            lib.filterAttrs (_: same: lib.length same > 1) (lib.groupBy (d: d.name) derivations)
          );
        in
        builtins.seq checked (
          if shared != [ ] then
            throw "crate2nix: `${(lib.head shared).name}.test.groups.${(lib.head shared).group}` in crate2nixConfig: a group must select tests in each crate that it is set for, so set it in `crates.<member>`; only `rest` can be set for several crates"
          else if duplicates != [ ] then
            fail (lib.head duplicates) "a partition of another group has the same name"
          else
            lib.listToAttrs derivations
        );

      # The single test targets of the crate `packageId` that its
      # `crates.<key>` layers have `test.run` settings for, with the names of
      # these layers: `{ integration.api = [ "crates.\"my_server\"" ]; lib =
      # { }; ... }`. The other layers are for several crates, so that a target
      # in them needn't be one of this crate, see `unusedTestingWarnings`.
      testTargetsFor =
        packageId:
        let
          # As in `testRunFor`.
          table = if crates.${packageId}.procMacro or false then tables.build else tables.target;
        in
        table.crates.${packageId}.testTargets or (lib.mapAttrs (_: _: { }) runKinds);

      # The settings of the examples (`kind = "example"`) or benchmarks
      # (`"bench"`) of the crate `packageId`: `{ targets = { <name> = {
      # enable; }; }; run = { "*" = { inputs; env; flags; preRun; postRun;
      # }; <name> = ...; }; }` (`run` for benchmarks only, `"*"` always).
      targetSettingsFor =
        kind: packageId:
        let
          # As in `testRunFor`.
          table = if crates.${packageId}.procMacro or false then tables.build else tables.target;
          entry =
            table.crates.${packageId}
              or table.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};
          settings = entry.targetSettings.${kind};
        in
        builtins.seq checked (
          {
            targets = settings.targets or { };
          }
          // lib.optionalAttrs (kind == "bench") {
            run = {
              "*" = lib.mapAttrs (_: o: o.default) benchRunOptions;
            }
            // (settings.run or { });
          }
        );

      # The names of the examples (`kind = "example"`) or benchmarks
      # (`"bench"`) that the `crates.<key>` layers of the crate `packageId`
      # have settings for, with the names of these layers: `{ gui_demo = [
      # "crates.\"my_lib\"" ]; }`. A name the crate doesn't have is an error
      # there; the other layers are for several crates.
      targetNamesFor =
        kind: packageId:
        let
          # As in `testRunFor`.
          table = if crates.${packageId}.procMacro or false then tables.build else tables.target;
        in
        (table.crates.${packageId}.targetNames or { }).${kind} or { };

      # The crate's `skipNestedCrates` (`crates.<key>.skipNestedCrates`), or
      # `null` if no layer sets it.
      skipNestedCratesFor =
        packageId:
        (settingsFor {
          inherit packageId;
          variant = "normal";
        }).skipNestedCrates or null;

      # How the crate `packageId` is documented: its `doc` settings, `{
      # rustdocFlags; includeInDependents; features; }`. The same for every
      # role of the crate: it is documented once.
      docFor =
        packageId:
        let
          entry =
            tables.target.crates.${packageId}
              or tables.target.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};
        in
        builtins.seq checked (lib.mapAttrs (name: option: entry.doc.${name} or option.default) docOptions);

      # What `devInputs` (below, outside of `resolve`) needs of the config
      # for the crate `packageId` in a variant: `{ settings; devInputs;
      # definedBy; devInputsDefinedBy; }`, its merged settings, its
      # `devInputs` settings (`{ enable; inputs; env; }`), and for error
      # messages, functions from the name of an environment variable to where
      # its `env` and `devInputs.env` set it: "`allCrates.env.FOO` (in
      # `<file>`)".
      devInputsFor =
        {
          packageId,
          forBuildPlatform,
          forTests,
          usesBuildPackages ? false,
        }:
        let
          entry = entryFor { inherit packageId usesBuildPackages; };
          variant = variantName { inherit forBuildPlatform forTests; };
          role = if forBuildPlatform then "buildPlatform" else "targetPlatform";
          definedBy =
            blocksOfLayer: var:
            lib.concatStringsSep ", " (
              lib.concatMap (
                layer:
                map ({ name, block, ... }: "`${name}${block}.env.${var}`${definedIn layer.files}") (
                  builtins.filter (
                    { options, ... }:
                    isSet options.env && lib.any (def: def.value ? ${var}) options.env.definitionsWithLocations
                  ) (blocksOfLayer layer)
                )
              ) entry.layers
            );
        in
        builtins.seq checked {
          inherit (entry.${variant}) settings;
          devInputs = lib.mapAttrs (
            name: option: entry.devInputs.${role}.${name} or option.default
          ) devInputsOptions;
          definedBy = definedBy (blocksOf variants.${variant});
          devInputsDefinedBy = definedBy (devInputsBlocksOf role);
        };

      # The crate's `test.manifestDirInStore`.
      testManifestDirInStoreFor =
        packageId:
        let
          # As in `testRunFor`.
          table = if crates.${packageId}.procMacro or false then tables.build else tables.target;
          entry =
            table.crates.${packageId}
              or table.defaults.${if crates.${packageId} ? localCrate then "local" else "other"};
        in
        builtins.seq checked (entry.testRun.manifestDirInStore or true);

      allLayers = [
        targetLayers.allCrates
        targetLayers.localCrates
        targetLayers.dependencyCrates
      ]
      ++ builtins.attrValues targetLayers.crates;

      # " (in <files>)", for messages about a layer that `files` define.
      definedIn =
        files:
        lib.optionalString (files != [ ]) " (in ${lib.concatMapStringsSep ", " (f: "`${f}`") files})";

      # Errors in the layers themselves: names that aren't options (with a
      # hint for those of `rejectedHints`, suggestions for typos) and flags
      # that belong in profiles.
      layerErrors = lib.concatMap (
        {
          name,
          evaluation,
          files,
        }:
        let
          where = definedIn files;
          # The names defined at `path` that aren't options there.
          unknownAt =
            path:
            let
              declared = lib.attrByPath path { } evaluation.options;
              defined = lib.attrByPath path { } evaluation.config;
              candidates = builtins.filter (o: o != "_module" && !(declared.${o}.internal or false)) (
                builtins.attrNames declared
              );
              suggestions =
                unknown:
                lib.take 3 (
                  lib.sortOn (lib.strings.levenshtein unknown) (
                    builtins.filter (lib.strings.levenshteinAtMost 3 unknown) candidates
                  )
                );
              settingPath = lib.concatMapStrings (p: ".${p}") path;
            in
            map (
              unknown:
              let
                option = "`${name}${settingPath}.${unknown}`${where}";
                found = suggestions unknown;
              in
              if
                rejectedHints ? ${unknown}
                && !(lib.elem path [
                  [ "test" ]
                  [ "example" ]
                  [ "bench" ]
                ])
              then
                "${option} is not an option: ${rejectedHints.${unknown}}"
              else
                "${option} is not an option."
                +
                  lib.optionalString (found != [ ])
                    " Did you mean ${lib.concatMapStringsSep ", " (o: "`${name}${settingPath}.${o}`") found}?"
            ) (builtins.filter (n: !(declared ? ${n})) (builtins.attrNames defined));
          blocks = [
            {
              label = name;
              settings = evaluation.config;
            }
            {
              label = "${name}.buildPlatform";
              settings = evaluation.config.buildPlatform;
            }
            {
              label = "${name}.targetPlatform";
              settings = evaluation.config.targetPlatform;
            }
            {
              label = "${name}.test.build";
              settings = evaluation.config.test.build;
            }
          ]
          ++ map (kind: {
            label = "${name}.${kind}.build";
            settings = evaluation.config.${kind}.build;
          }) targetKinds;
          unknown = lib.concatMap unknownAt (
            [
              [ ]
              [ "buildPlatform" ]
              [ "targetPlatform" ]
              [ "test" ]
              [
                "test"
                "build"
              ]
              [
                "test"
                "nextest"
              ]
              [ "checks" ]
              [ "doc" ]
              [ "devInputs" ]
              [
                "buildPlatform"
                "devInputs"
              ]
              [
                "targetPlatform"
                "devInputs"
              ]
            ]
            ++ lib.concatMap (kind: [
              [ kind ]
              [
                kind
                "build"
              ]
            ]) targetKinds
            ++ map (check: [
              "checks"
              check
            ]) (builtins.attrNames checkOptions)
          );
        in
        unknown
        ++ lib.concatMap (
          { label, settings }:
          map (
            flag:
            "`${label}.extraRustcOpts` sets `${flag}`: use cargo profiles instead, e.g. `cargoProfiles.release.package.<name>.${flag}`, see https://nix-community.github.io/crate2nix/32_configuring/60_profiles/"
          ) (profileFlags settings.extraRustcOpts)
          ++
            map
              (
                name:
                "`${label}.env.${name}` is an argument of buildRustCrate, not an environment variable: use the setting of that name, if there is one, or `overrideBuildRustCrateArgs`."
              )
              (
                builtins.filter (name: builtins.elem name buildRustCrateArguments) (builtins.attrNames settings.env)
              )
          ++
            map
              (
                name:
                "`${label}.env.${name}` is an attribute of the derivation, not an environment variable: use `overrideBuildRustCrateArgs` if you really need to change it."
              )
              (builtins.filter (name: builtins.elem name derivationAttributes) (builtins.attrNames settings.env))
        ) blocks
        ++
          lib.concatMap
            (
              { label, settings }:
              map
                (
                  name:
                  "`${label}.devInputs.env.${name}` is an attribute of a derivation, not an environment variable."
                )
                (builtins.filter (name: !(isEnvironmentVariable name)) (builtins.attrNames settings.devInputs.env))
            )
            [
              {
                label = name;
                settings = evaluation.config;
              }
              {
                label = "${name}.buildPlatform";
                settings = evaluation.config.buildPlatform;
              }
              {
                label = "${name}.targetPlatform";
                settings = evaluation.config.targetPlatform;
              }
            ]
      ) allLayers;

      members = builtins.attrNames memberTargets;

      # Errors for checks and test runs in a `crates.<key>` that only matches
      # crates that aren't workspace members: only these have any.
      nonMemberErrors = lib.concatLists (
        lib.mapAttrsToList (
          key: layer:
          let
            inherit (testingAskedFor layer.evaluation) paths;
            parsed = parseKey key;
            # Invalid keys are errors of their own (see `keyErrors`).
            isValid = builtins.match "[^@:]+(@.*)?" key != null;
            matches =
              id:
              crates.${id}.crateName == parsed.name
              && (parsed.version == null || versionMatches parsed.version crates.${id}.version);
            matching = builtins.filter matches (builtins.attrNames crates);
          in
          lib.optional (paths != [ ] && isValid && !(lib.any matches members) && matching != [ ])
            "${
              lib.concatMapStringsSep ", " (path: "`${layer.name}.${path}`") paths
            }${definedIn layer.files}: only workspace members have checks, test runs, examples and benchmarks, but the key matches only ${
              lib.concatMapStringsSep ", " (id: "`${labels.${id}}`") matching
            }."
        ) targetLayers.crates
      );

      errors =
        keyErrors { inherit config crates; }
        ++ layerErrors
        ++ lib.optionals (memberTargets != null) nonMemberErrors;

      /*
        Whether the test build of the workspace member `packageId` may have
        the target `name` of the kind `kind`: unless it certainly doesn't.
        Cargo.nix doesn't record all of them (see `recordedTestTargets` in
        default.nix), so this also looks for the file, if the source is a
        path (then nothing is built for that) and neither the config nor a
        crate override may add files to it.
      */
      mayHaveTarget =
        kind: name: packageId:
        let
          crate = crates.${packageId};
          src = crate.localCrate.src or null;
          settings = settingsFor (
            {
              inherit packageId;
            }
            # As `rootGraphOf` in default.nix builds it.
            // (
              if crate.procMacro or false then
                {
                  variant = "buildPlatformTests";
                  usesBuildPackages = true;
                }
              else
                { variant = "tests"; }
            )
          );
          mayAddFiles =
            hasCrateOverride packageId
            || lib.any (name: settings ? ${name}) [
              "src"
              "workspaceMember"
              "patches"
              "preConfigure"
              "postConfigure"
              "preBuild"
              "overrideBuildRustCrateArgs"
            ];
          files = {
            bins = [ "src/bin/${name}.rs" ] ++ lib.optional (name == crate.crateName) "src/main.rs";
            integration = [
              "tests/${name}.rs"
              "tests/${name}/main.rs"
              # The name that older nixpkgs give the latter.
              "tests/${lib.removeSuffix "_main" name}/main.rs"
            ];
          };
        in
        builtins.elem name memberTargets.${packageId}.${kind}
        ||
          files ? ${kind}
          && valueOr true (
            mayAddFiles
            || !(builtins.isPath src)
            || lib.any (file: builtins.pathExists (src + "/${file}")) files.${kind}
          );

      # A warning for checks and test runs in the layers for several crates
      # that apply to no workspace member.
      unusedTestingWarnings =
        let
          isLocal = id: crates.${id} ? localCrate;
          unusedIn =
            layer: layerMembers:
            let
              asked = testingAskedFor layer.evaluation;
              inLayer = lib.optionalString (layer.name != "allCrates") " in `${layer.name}`";
              unknownTargets =
                kind:
                let
                  known = lib.unique (lib.concatMap (id: memberTargets.${id}.${kind}) layerMembers);
                in
                map (
                  name:
                  let
                    similar = lib.take 3 (builtins.filter (lib.strings.levenshteinAtMost 2 name) known);
                  in
                  "`${layer.name}.test.run.${kind}.${name}`${definedIn layer.files}: neither Cargo.nix nor the sources have this test target for a workspace member${inLayer}."
                  +
                    lib.optionalString (similar != [ ])
                      " Did you mean ${lib.concatMapStringsSep ", " (n: "`${n}`") similar}?"
                ) (builtins.filter (name: !(lib.any (mayHaveTarget kind name) layerMembers)) asked.targets.${kind});
            in
            if asked.paths == [ ] then
              [ ]
            else if layerMembers == [ ] then
              [
                "${
                  lib.concatMapStringsSep ", " (path: "`${layer.name}.${path}`") asked.paths
                }${definedIn layer.files}: only workspace members have checks, test runs, examples and benchmarks, and none of them is${inLayer}."
              ]
            else
              lib.concatMap unknownTargets (builtins.attrNames runKinds);
          unused =
            unusedIn targetLayers.allCrates members
            ++ unusedIn targetLayers.localCrates (builtins.filter isLocal members)
            ++ unusedIn targetLayers.dependencyCrates (builtins.filter (id: !(isLocal id)) members);
        in
        lib.optional (unused != [ ]) (
          "crate2nix: these settings of crate2nixConfig have no effect:"
          + lib.concatMapStrings (w: "\n  * ${w}") unused
        );

      # The workspace members that a key of `crates` names.
      membersFor =
        key:
        let
          parsed = parseKey key;
        in
        builtins.filter (
          id:
          crates.${id}.crateName == parsed.name
          && (parsed.version == null || versionMatches parsed.version crates.${id}.version)
        ) (builtins.filter (id: crates ? ${id}) members);

      # A warning for `doc.features` where it can't apply: it chooses the
      # features of a documented workspace member, so it has no effect in
      # `dependencyCrates` and in a `crates.<key>` that matches no member.
      unusedDocFeaturesWarnings =
        let
          setIn = layer: valueOr false (isSetByUser layer.evaluation.options.doc.features);
          matchesMember = key: membersFor key != [ ];
          unused =
            lib.optional (setIn targetLayers.dependencyCrates) "`dependencyCrates.doc.features`${definedIn targetLayers.dependencyCrates.files}: the dependencies are documented with the features that the docs of the members give them."
            ++ lib.concatLists (
              lib.mapAttrsToList (
                key: layer:
                lib.optional (setIn layer && !(matchesMember key))
                  "`${layer.name}.doc.features`${definedIn layer.files}: only workspace members are documented with features of their own, but the key matches none."
              ) targetLayers.crates
            );
        in
        lib.optional (unused != [ ]) (
          "crate2nix: these settings of crate2nixConfig have no effect:"
          + lib.concatMapStrings (w: "\n  * ${w}") unused
        );

      # Merges every combination up front, so that conflicts show up before
      # any crate is built, also in variants that a crate isn't built in.
      # The normal variant first, the one that most crates are built in.
      conflictsChecked =
        lib.all
          (
            perVariant:
            lib.all (variant: forceSettings perVariant.${variant}.settings) (builtins.attrNames variants)
            && builtins.deepSeq perVariant.checks true
            && builtins.deepSeq perVariant.doc true
            && forceTestRun perVariant.testRun
            && builtins.seq (perVariant.testRun.engine or null) (forceNextest perVariant.nextest)
            && forceTestGroups (perVariant.testRun.groups or { })
            && lib.all (kind: forceTargetSettings perVariant.targetSettings.${kind}) targetKinds
          )
          (
            lib.concatMap (table: builtins.attrValues table.defaults ++ builtins.attrValues table.crates) (
              [ tables.target ] ++ lib.optional isCross tables.build
            )
          );

      # The crates that can be built to run during the build: proc-macros,
      # build dependencies and everything they depend on (whatever the
      # features and targets), and for the tests of local proc-macros, their
      # dev-dependencies.
      buildPlatformCandidates = map (c: c.key) (
        builtins.genericClosure {
          startSet = map (key: { inherit key; }) (
            builtins.filter (id: crates.${id}.procMacro or false) (builtins.attrNames crates)
            ++ lib.concatMap (
              c:
              map (d: d.packageId) (
                c.buildDependencies or [ ]
                ++ lib.optionals (c ? localCrate && c.procMacro or false) (c.devDependencies or [ ])
              )
            ) (builtins.attrValues crates)
          );
          operator = { key }: map (d: { key = d.packageId; }) (crates.${key}.dependencies or [ ]);
        }
      );
      # When cross-compiling: the crates built for the build platform that
      # get CPU-specific flags.
      withTargetSpecificFlags = builtins.filter (
        packageId:
        hasTargetSpecificFlags (
          (settingsFor {
            inherit packageId;
            variant = "buildPlatform";
            usesBuildPackages = true;
          }).extraRustcOpts or [ ]
        )
      ) buildPlatformCandidates;

      # `test.groups` in layers whose members all leave `checks.testGroups`
      # unset. With `enable = false`, that is on purpose.
      unusedTestGroupsWarnings =
        let
          isUnset =
            id:
            let
              entry =
                tables.target.crates.${id}
                  or tables.target.defaults.${if crates.${id} ? localCrate then "local" else "other"};
            in
            entry.checks.testGroups.enable or null == null;
          isLocal = id: crates.${id} ? localCrate;
          unused = map ({ layer, ... }: layer) (
            builtins.filter
              (
                { layer, members }:
                members != [ ] && layer.evaluation.config.test.groups != { } && lib.all isUnset members
              )
              (
                [
                  {
                    layer = targetLayers.allCrates;
                    inherit members;
                  }
                  {
                    layer = targetLayers.localCrates;
                    members = builtins.filter isLocal members;
                  }
                ]
                ++ lib.mapAttrsToList (key: layer: {
                  inherit layer;
                  members = membersFor key;
                }) targetLayers.crates
              )
          );
        in
        map (
          layer:
          "crate2nix: `${layer.name}.test.groups`${definedIn layer.files} of crate2nixConfig has no effect without the check `testGroups`: set `${layer.name}.checks.testGroups.enable = true`."
        ) unused;

      warnings =
        config.warnings
        ++ lib.optionals (memberTargets != null) (
          unusedTestingWarnings ++ unusedTestGroupsWarnings ++ unusedDocFeaturesWarnings
        )
        ++ lib.optional (isCross && withTargetSpecificFlags != [ ]) ''
          crate2nix: crates built to run on the build platform get CPU-specific flags
          (`-C target-cpu` or `-C target-feature`) from crate2nixConfig when cross-compiling:
          ${lib.concatMapStringsSep ", " (id: "`${labels.${id}}`") (lib.take 5 withTargetSpecificFlags)}${
            lib.optionalString (lib.length withTargetSpecificFlags > 5) ", …"
          }. Set them for the target only, in `targetPlatform` blocks (e.g.
          `allCrates.targetPlatform.extraRustcOpts`) or with the `targetFeatures` argument.'';
      checked =
        if errors != [ ] then
          throw ("crate2nix: invalid crate2nixConfig:\n" + lib.concatMapStrings (e: "  * ${e}\n") errors)
        else
          builtins.seq conflictsChecked (lib.foldl' (acc: w: lib.warn w acc) true warnings);

      # The crates whose compilation the config changes, by package id.
      touches = lib.filterAttrs (
        packageId: _:
        lib.any (variant: settingsFor { inherit packageId variant; } != { }) [
          "normal"
          "buildPlatform"
          "tests"
        ]
      ) crates;

      # Whether any layer has settings for only one of the two roles
      # (`buildPlatform` or `targetPlatform`): a crate that is built in both
      # needs two derivations then.
      hasRoleSettings = lib.any (
        { evaluation, ... }:
        lib.any
          (
            role:
            lib.any (name: isSet evaluation.options.${role}.${name}) (
              builtins.filter (name: evaluation.options.${role} ? ${name}) settingNames
            )
          )
          [
            "buildPlatform"
            "targetPlatform"
          ]
      ) allLayers;

      # Whether any layer has `test.build` settings, for the target or (when
      # cross-compiling) for the build platform: without, the crates of the
      # test graph get the same settings as those of `build`.
      hasTestBuildSettings =
        let
          buildLayers = layersFor evaluations.build;
        in
        lib.any
          (
            { evaluation, ... }:
            lib.any (name: isSet evaluation.options.test.build.${name}) (
              builtins.filter (name: evaluation.options.test.build ? ${name}) settingNames
            )
          )
          (
            allLayers
            ++ lib.optionals isCross (
              [
                buildLayers.allCrates
                buildLayers.localCrates
                buildLayers.dependencyCrates
              ]
              ++ builtins.attrValues buildLayers.crates
            )
          );

      # The merged settings of every crate, by `<name>@<version>` (with the
      # package id if that isn't unique), for inspection.
      byCrate = lib.mapAttrs' (
        packageId: crate:
        lib.nameValuePair labels.${packageId} (
          lib.mapAttrs (variant: _: settingsFor { inherit packageId variant; }) variants
        )
      ) crates;

      # The lints of `lints = "cargo"` for the crate `packageId`: those of
      # its `[lints]` (`cargoLints` of Cargo.nix, only for local crates)
      # that cargo passes to rustc.
      cargoLintsFor =
        packageId:
        builtins.intersectAttrs (lib.genAttrs rustcLintTools (_: null)) (
          crates.${packageId}.cargoLints or { }
        );

      # Applies prepared settings (see `prepare`) to `attrs`, the
      # `buildRustCrate` arguments of the crate `packageId`.
      applyPrepared =
        packageId: listsAsArguments: attrs: p:
        let
          applied =
            attrs
            // lib.mapAttrs (name: value: (attrs.${name} or [ ]) ++ value) (
              removeAttrs p.lists listsAsArguments
            )
            // lib.mapAttrs (
              name: value:
              lib.concatStringsSep "\n" (
                lib.filter (s: s != "") [
                  (attrs.${name} or "")
                  value
                ]
              )
            ) p.hooks
            # As attributes of the derivation, like crate overrides set them.
            // (if p.env != null then p.env else { })
            // searchCrateInNewSrc attrs (
              single
              // lib.optionalAttrs ((p.settings.workspaceMember or null) != null) {
                workspace_member = member;
              }
            );
          # The builder interpolates the directory in a double-quoted cd.
          member =
            let
              relative = crates.${packageId}.localCrate.relativePath or null;
              path =
                if p.settings.workspaceMember != true then
                  p.settings.workspaceMember
                else if relative == null then
                  throw "crate2nix: workspaceMember = true requires a local crate with a relative path (${packageId})"
                else if relative == "" then
                  "."
                else
                  lib.removePrefix "/" relative;
            in
            assert lib.assertMsg (
              path != ""
              && !(lib.hasPrefix "/" path)
              && !(lib.any (c: lib.hasInfix c path) [
                "\""
                "$"
                "`"
                "\\"
                "\n"
              ])
              && !(lib.elem ".." (lib.splitString "/" path))
            ) "crate2nix: invalid workspaceMember for ${packageId}: ${path}";
            if lib.hasPrefix "-" path then "./${path}" else path;
          single =
            if (p.single.lints or null) == "cargo" then
              let
                lints = cargoLintsFor packageId;
              in
              # Without lints, no `lints` at all: a `buildRustCrate` that
              # doesn't know `lints` would make it an attribute of the
              # derivation.
              builtins.removeAttrs p.single [ "lints" ] // lib.optionalAttrs (lints != { }) { inherit lints; }
            else
              p.single;
        in
        lib.foldl' (acc: f: acc // searchCrateInNewSrc acc (f acc)) applied p.overrides;
    in
    {
      # Each layer evaluated on its own, for inspection: its settings before
      # merging with other layers.
      layers = {
        inherit
          (lib.mapAttrs (_: l: l.evaluation.config) {
            inherit (targetLayers) allCrates localCrates dependencyCrates;
          })
          allCrates
          localCrates
          dependencyCrates
          ;
        crates = lib.mapAttrs (_: l: l.evaluation.config) targetLayers.crates;
      };

      # The `rustfmt` of the `fmt` check of a crate built with the package set
      # `pkgs`: that of `toolchain`, if any, else nixpkgs'. It runs on the
      # build platform.
      rustfmtFor =
        pkgs:
        let
          toolchain = toolchainFunction config.toolchain;
        in
        if toolchain == null then pkgs.pkgsBuildHost.rustfmt else toolchain pkgs.pkgsBuildHost;

      inherit
        config
        errors
        settingsFor
        checksFor
        testRunFor
        testEngineFor
        testGroupsFor
        testTargetsFor
        targetSettingsFor
        targetNamesFor
        docFor
        devInputsFor
        skipNestedCratesFor
        testManifestDirInStoreFor
        byCrate
        touches
        hasRoleSettings
        hasTestBuildSettings
        warnings
        ;

      validated = checked;

      apply =
        {
          packageId,
          forBuildPlatform,
          forTests,
          forTargets ? null,
          usesBuildPackages ? false,
          listsAsArguments ? [ ],
        }:
        attrs:
        let
          variant = variantName { inherit forBuildPlatform forTests forTargets; };
          prepared = preparedFor { inherit packageId variant usesBuildPackages; };
        in
        builtins.seq checked (
          if prepared.isEmpty then attrs else applyPrepared packageId listsAsArguments attrs prepared
        );

      # The lists of the config that are arguments of `buildRustCrate`
      # (`extraRustcOpts`, `extraRustcOptsForBuildRs`, `buildInputs`,
      # `nativeBuildInputs`) for a crate: `{ }` if none is set. `apply {
      # listsAsArguments = <names>; }` leaves the lists `names` out.
      argumentListsFor =
        {
          packageId,
          forBuildPlatform,
          forTests,
          forTargets ? null,
          usesBuildPackages ? false,
        }:
        builtins.seq checked (
          builtins.intersectAttrs argumentLists
            (preparedFor {
              inherit packageId usesBuildPackages;
              variant = variantName { inherit forBuildPlatform forTests forTargets; };
            }).lists
        );
    };
}
