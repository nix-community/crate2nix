# The `crate2nixConfig` module of the generated Cargo.nix: its options, and
# the functions that evaluate it and apply it to the crates.
#
# The generated Cargo.nix includes this file as `internal.crate2nixConfigLib`.
# Status: prototype, see
# https://nix-community.github.io/crate2nix/30_building/36_crate2nix_config/
{ lib }:
let
  inherit (lib) mkOption types;

  # The value of an option that no definition sets, for the options that are
  # rejected with a hint (`rejectedOption`).
  unset = {
    _crate2nixUnset = true;
  };

  # An option that exists only to explain why it is not an option: setting
  # it is an error with `hint`, when the config is applied to a crate.
  rejectedOption =
    hint:
    mkOption {
      visible = false;
      default = unset;
      type = lib.mkOptionType {
        name = "rejected";
        description = "not an option";
        check = _: true;
        merge =
          loc: defs:
          if lib.all (def: def.value == unset) defs then
            unset
          else
            throw "crate2nix: `${lib.showOption loc}` is not an option of crate2nixConfig: ${hint}";
      };
    };

  rejectedOptions = {
    features = rejectedOption "crate2nix resolves the features of all crates before building them. Set the features of the workspace members with the `rootFeatures` argument, and those of dependencies in Cargo.toml.";
    dependencies = rejectedOption "dependencies come from Cargo.toml. To drop the dependencies of a workspace-hack crate, use `dropDependencies = true`, otherwise `overrideBuildRustCrateArgs`.";
    buildDependencies = rejectedOption "dependencies come from Cargo.toml. To drop the dependencies of a workspace-hack crate, use `dropDependencies = true`, otherwise `overrideBuildRustCrateArgs`.";
    devDependencies = rejectedOption "dev-dependencies come from Cargo.toml.";
    crateName = rejectedOption "the name comes from Cargo.toml.";
    version = rejectedOption "the version comes from Cargo.toml. Use the key `crates.\"<name>@<version>\"` to configure one version of a crate.";
    edition = rejectedOption "the edition comes from Cargo.toml.";
    crateBin = rejectedOption "the targets come from Cargo.toml. Use `overrideBuildRustCrateArgs` if you really need to change them.";
    procMacro = rejectedOption "the targets come from Cargo.toml.";
    type = rejectedOption "the crate types come from Cargo.toml.";
    release = rejectedOption "use cargo profiles: the `cargoProfile` and `cargoProfiles` arguments, see https://nix-community.github.io/crate2nix/30_building/60_profiles/";
    codegenUnits = rejectedOption "use cargo profiles, e.g. `cargoProfiles.release.package.<name>.codegen-units`, see https://nix-community.github.io/crate2nix/30_building/60_profiles/";
    buildTests = rejectedOption "test builds are separate attributes: `workspaceMembers.<name>.checks.tests` and `buildTests`; configure them under `test.build`.";
    useClippy = rejectedOption "clippy is a check: enable it with `checks.clippy.enable = true` and build `workspaceMembers.<name>.checks.clippy`.";
  };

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
        script. Merged by name, the most specific layer wins.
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
        The most specific layer that sets it wins.
      '';
    };
    lints = mkOption {
      type = types.nullOr (
        types.either (types.enum [ "cargo" ]) (types.attrsOf (types.attrsOf types.raw))
      );
      default = null;
      description = ''
        The lints of the crate: `"cargo"` for the `[lints]` table of its
        Cargo.toml (with `[workspace.lints]`), or a table of that shape.
        Not implemented in the prototype: `"cargo"` needs Cargo.nix to carry
        the tables.
      '';
    };
    src = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = ''
        Replaces the crate's source, e.g. a `lib.fileset.toSource` with
        more files for its tests (under `test.build`). The most specific
        layer that sets it wins.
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
        here are not checked by crate2nix.
      '';
    };
  }
  // rejectedOptions;

  # The settings of one test target, kind or crate when the tests run. They
  # don't change the compiled test executables.
  runOptions = {
    enable = mkOption {
      type = types.nullOr types.bool;
      default = null;
      description = "Whether these tests run. The most specific layer that sets it wins; they run by default.";
    };
    inputs = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = "Packages in `PATH` (and the other variables of `buildInputs`) when the tests run. Appended.";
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
      description = "Environment variables for the test executables. Merged by name, the most specific wins.";
    };
    flags = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Arguments for the test executables, e.g. `[ \"--skip\" \"slow\" ]`. Appended.";
    };
    preRun = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands before the tests run. Concatenated.";
    };
    postRun = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands after the tests ran. Concatenated.";
    };
    runner = mkOption {
      type = types.nullOr (types.functionTo types.raw);
      default = null;
      description = ''
        A function that returns the derivation that runs one test target,
        given `{ runScript, testExecutable, testName, kind, env, flags,
        inputs, src, build, testBinaries, pkgs, ... }`. `runScript` runs the
        test like the default runner does. `null` uses the default runner,
        in the build sandbox. The most specific layer that sets it wins.
      '';
    };
  };

  runSubmodule = types.submodule { options = runOptions; };

  # `test.run."*"`, `test.run.<kind>."*"` and `test.run.<kind>.<target>`.
  testRunSubmodule = types.submodule {
    options = {
      "*" = mkOption {
        type = runSubmodule;
        default = { };
        description = "Settings for running all tests of the crate.";
      };
    }
    // lib.genAttrs [ "lib" "bins" "integration" "doc" ] (
      kind:
      mkOption {
        type = types.attrsOf runSubmodule;
        default = { };
        description = ''
          Settings for running the ${kind} tests: `"*"` for all of them, or
          a target name.
        '';
      }
    );
  };

  checkSubmodule = types.submodule {
    options = {
      enable = mkOption {
        type = types.nullOr types.bool;
        default = null;
        description = "Whether the check exists for the crate (a workspace member). The most specific layer wins.";
      };
      check = mkOption {
        type = types.nullOr types.raw;
        default = null;
        description = "For a check that isn't built in: its definition (`crate2nix.lib.mkCheck`).";
      };
    };
  };

  # The options of a layer: `allCrates`, `localCrates` or `crates.<key>`.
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
    }
    // {
      buildPlatform = mkOption {
        type = types.submodule { options = buildOptions; };
        default = { };
        description = ''
          Settings for the crate where it is built to run during the build:
          as a build dependency, a proc-macro or a dependency of one of them.
          Applied after the settings for both roles.
        '';
      };
      test = mkOption {
        type = types.submodule {
          options = {
            build = mkOption {
              type = types.submodule { options = buildOptions; };
              default = { };
              description = ''
                Settings for compiling the crate in the test graph only (the
                crates of `checks` and `buildTests`), never for `build`.
              '';
            };
            run = mkOption {
              type = testRunSubmodule;
              default = { };
              description = "Settings for running the tests, without recompiling them.";
            };
          };
        };
        default = { };
        description = "Settings for the tests of the crate.";
      };
      checks = mkOption {
        type = types.attrsOf checkSubmodule;
        default = { };
        description = ''
          The checks of the crate, for workspace members:
          `workspaceMembers.<name>.checks.<check>`. Built in: `tests`, `doc`,
          `clippy`, `fmt`.
        '';
      };
    };
in
rec {
  # The module that declares the options of `crate2nixConfig`.
  optionsModule = {
    options = {
      allCrates = mkOption {
        type = types.submodule { options = layerOptions { }; };
        default = { };
        description = "Settings for every crate: workspace members and dependencies.";
      };
      localCrates = mkOption {
        type = types.submodule { options = layerOptions { }; };
        default = { };
        description = ''
          Settings for the crates of the workspace: its members and path
          dependencies. Applied after `allCrates`.
        '';
      };
      crates = mkOption {
        type = types.attrsOf (types.submodule { options = layerOptions { crateKey = true; }; });
        default = { };
        description = ''
          Settings for the crates with a name, `crates.<name>`, or one version,
          `crates."<name>@<version>"`, in cargo's package-id syntax: the
          version can be partial, e.g. `"ring@0.17"`. Applied after
          `localCrates`, `<name>` before `<name>@<version>`.
        '';
      };
      warnings = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Warnings to print when the config is used.";
      };
    }
    // argumentOptions;
  };

  /*
    The arguments of Cargo.nix that are also options, with the same names
    and meanings. Their values come from `argumentsModule`: the argument if
    it is passed, which beats every module, else what the modules set, else
    the argument's default.
  */
  argumentOptions = {
    rootFeatures = mkOption {
      type = types.listOf types.str;
      description = "The features to enable for the root crate or the workspace members.";
    };
    featureUnification = mkOption {
      type = types.enum [
        "package"
        "workspace"
      ];
      description = ''
        How the features of dependencies are unified between workspace
        members: "package" separately for each member, "workspace" across
        all of them.
      '';
    };
    resolverVersion = mkOption {
      type = types.enum [
        "1"
        "2"
        "3"
      ];
      description = "Cargo's feature resolver version; the default is read from Cargo.toml.";
    };
    cargoProfile = mkOption {
      type = types.nullOr types.str;
      description = "The cargo profile to build with, like `cargo build --profile`.";
    };
    cargoProfiles = mkOption {
      type = types.attrsOf types.anything;
      description = ''
        Changes to the profiles of Cargo.toml, with the structure of its
        `[profile]` table, e.g. `{ release.debug = 1; }`. The definitions of
        several modules are merged.
      '';
    };
    applyCargoProfiles = mkOption {
      type = types.nullOr types.bool;
      description = "Whether to build with the settings of the cargo profile; `null` decides automatically.";
    };
    cargoProfileDefaults = mkOption {
      type = types.bool;
      description = "Whether profiles start with cargo's built-in defaults.";
    };
    targetFeatures = mkOption {
      type = types.listOf types.str;
      description = "Elements for the `-C target-feature=` argument of `rustc` (prefixed with `+`).";
    };
    extraTargetFlags = mkOption {
      type = types.attrsOf types.anything;
      description = "Additional target attributes for conditional dependencies, e.g. `{ tracing_unstable = true; }`.";
    };
    dotCargoConfig = mkOption {
      type = types.nullOr (types.either types.bool (types.attrsOf types.anything));
      description = "Whether, or with which settings, to apply `.cargo/config.toml`.";
    };
    localCratesSrc = mkOption {
      type = types.raw;
      description = "A function from a local crate's directory relative to Cargo.nix to its source.";
    };
    localCratesFileset = mkOption {
      type = types.nullOr types.raw;
      description = "A function from information about a local crate to the `lib.fileset` of its source.";
    };
    buildRustCrateForPkgs = mkOption {
      type = types.raw;
      description = "A function from a package set to the `buildRustCrate` to build crates with.";
    };
    defaultCrateOverrides = mkOption {
      type = types.raw;
      description = ''
        The crate overrides of `buildRustCrate`. Setting it replaces
        nixpkgs' `pkgs.defaultCrateOverrides`; extend them with
        `pkgs.defaultCrateOverrides // { … }`.
      '';
    };
  };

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
    The module that defines the argument options (`argumentOptions`) from
    the values of the arguments of Cargo.nix, `values`: with priority 10
    (stronger than `lib.mkForce`) for those in `passed` (the arguments that
    the caller passed), so that they beat the modules, otherwise as option
    defaults (`lib.mkOptionDefault`), so that any module beats them.
  */
  argumentsModule =
    { values, passed }:
    {
      config = lib.mapAttrs (
        name: value: if passed.${name} or false then lib.mkOverride 10 value else lib.mkOptionDefault value
      ) (builtins.intersectAttrs argumentOptions values);
    };

  /*
    The arguments of Cargo.nix with the values of the evaluated config
    `config`, for those that are options.
  */
  argumentValues = config: builtins.intersectAttrs argumentOptions config;

  /*
    Evaluates `modules` (a list of modules) with `lib.evalModules`, with the
    package set `pkgs` as the module argument `pkgs`.
  */
  /*
    The settings of the base configs that `baseConfig` chooses, by name.
    Defined with priority 1200: they beat the defaults of the arguments of
    Cargo.nix (`lib.mkOptionDefault`, 1500), and any definition in a module
    beats them, also with `lib.mkDefault` (1000).

    A base config doesn't change once it is released: new defaults go into
    a base config with a new name.
  */
  baseConfigs =
    let
      base = lib.mkOverride 1200;
      v0_16 = {
        # Build with the cargo profile and cargo's defaults for it, and
        # with the settings of .cargo/config.toml, like cargo.
        applyCargoProfiles = base true;
        cargoProfileDefaults = base true;
        dotCargoConfig = base true;
        # Warnings of the workspace's own crates show in the build log.
        localCrates.capLints = base "warn";
        # Planned: `localCrates.lints = "cargo"` once Cargo.nix carries
        # `[lints]`, which must happen before 0.16 is released or go into a
        # later base config.
        localCrates.checks.tests.enable = base true;
      };
    in
    {
      "0.16" = v0_16;
      # Plus one feature resolution for all workspace members, which also
      # lets them share one evaluation of their dependencies.
      "0.16-workspace" = v0_16 // {
        featureUnification = base "workspace";
      };
    };

  # The module with the `baseConfig` option and the settings it chooses.
  baseConfigModule =
    { config, ... }:
    {
      options.baseConfig = mkOption {
        type = types.nullOr (types.enum (builtins.attrNames baseConfigs));
        default = null;
        description = ''
          Pre-configured defaults, by the crate2nix release that introduced
          them, e.g. "0.16" or "0.16-workspace". `null` keeps the defaults
          of crate2nix 0.15. Every setting can still be changed by a module,
          and arguments passed to Cargo.nix win.
        '';
      };
      config = lib.mkMerge (
        lib.mapAttrsToList (name: settings: lib.mkIf (config.baseConfig == name) settings) baseConfigs
      );
    };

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

  # Whether a value is what an option is without definitions: a layer that
  # only has such values changes nothing.
  isNeutral =
    value:
    value == null
    || value == [ ]
    || value == { }
    || value == ""
    || value == false
    || value == unset
    || (
      builtins.isAttrs value && !(lib.isDerivation value) && lib.all isNeutral (builtins.attrValues value)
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
        if lib.hasInfix ":" key then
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

  # All layers of `config` with their names, for checks: `[ { name; layer; } ]`.
  namedLayers =
    config:
    let
      withSubLayers = name: layer: [
        {
          inherit name layer;
        }
        {
          name = "${name}.buildPlatform";
          layer = layer.buildPlatform;
        }
        {
          name = "${name}.test.build";
          layer = layer.test.build;
        }
      ];
    in
    withSubLayers "allCrates" config.allCrates
    ++ withSubLayers "localCrates" config.localCrates
    ++ lib.concatLists (lib.mapAttrsToList (key: withSubLayers "crates.\"${key}\"") config.crates);

  /*
    Resolves the evaluated config for the crates of Cargo.nix:

    * `evaluations`: `{ target; build; }`, the evaluated modules for the
      package set of the target and for that of the build platform (the same
      unless cross-compiling).
    * `crates`: the crates of Cargo.nix by package id.
    * `isCross`: whether the build platform differs from the host platform.

    Returns `{ config; apply; touches; hasBuildPlatformSettings; warnings; }`,
    where `apply { packageId, forBuildPlatform, forTests, usesBuildPackages }
    attrs` applies the config to the `buildRustCrate` arguments `attrs` of a
    crate: `forBuildPlatform` for a crate that runs during the build,
    `forTests` in the test graph, `usesBuildPackages` if it is built with
    `pkgs.buildPackages` (cross-compiling).
  */
  resolve =
    {
      evaluations,
      crates,
      isCross,
    }:
    let
      config = evaluations.target.config;
      errors =
        keyErrors { inherit config crates; }
        ++ lib.concatMap (
          { name, layer }:
          # Forces the rejected options, which throw if they are set.
          builtins.deepSeq (map (n: layer.${n}) (builtins.attrNames rejectedOptions)) (
            map (
              flag:
              "`${name}.extraRustcOpts` sets `${flag}`: use cargo profiles instead, e.g. `cargoProfiles.release.package.<name>.${flag}`, see https://nix-community.github.io/crate2nix/30_building/60_profiles/"
            ) (profileFlags layer.extraRustcOpts)
          )
        ) (namedLayers config);
      warnings =
        config.warnings
        ++ lib.optional (isCross && hasTargetSpecificFlags config.allCrates.extraRustcOpts) ''
          crate2nix: `allCrates.extraRustcOpts` has CPU-specific flags (`-C target-cpu` or
          `-C target-feature`), which also apply to the crates built to run on the build
          platform when cross-compiling. Put them into `localCrates`, `crates.<name>` or
          the `targetFeatures` argument instead, or move flags for build-time crates into
          `allCrates.buildPlatform`.'';
      checked =
        if errors != [ ] then
          throw ("crate2nix: invalid crate2nixConfig:\n" + lib.concatMapStrings (e: "  * ${e}\n") errors)
        else
          lib.foldl' (acc: w: lib.warn w acc) true warnings;

      keysByName = lib.groupBy (k: k.name) (
        map (key: parseKey key // { inherit key; }) (builtins.attrNames config.crates)
      );

      # The layers of the crate `packageId` for the evaluated config `cfg`,
      # least specific first.
      layersFor =
        cfg: packageId:
        let
          crate = crates.${packageId};
        in
        [ cfg.allCrates ]
        ++ lib.optional (crate ? localCrate) cfg.localCrates
        ++ map (k: cfg.crates.${k.key}) (matchingKeys keysByName crate);

      appendedLists = [
        "extraRustcOpts"
        "extraRustcOptsForBuildRs"
        "extraLinkFlags"
        "buildInputs"
        "nativeBuildInputs"
        "propagatedBuildInputs"
        "patches"
      ];
      concatenatedHooks = [
        "preConfigure"
        "postConfigure"
        "preBuild"
        "postBuild"
        "postInstall"
      ];
      singleValues = [
        "capLints"
        "lints"
        "src"
      ];
      settingNames =
        appendedLists
        ++ concatenatedHooks
        ++ singleValues
        ++ [
          "env"
          "dropDependencies"
          "overrideBuildRustCrateArgs"
        ];

      # Whether a layer changes how a crate is compiled.
      isActive = layer: lib.any (name: !(isNeutral (layer.${name} or null))) settingNames;

      /*
        The settings of `layers` (least specific first) combined into one
        set, or null if none of them changes anything: lists appended,
        hooks concatenated, `env` merged, and the last non-null single value.
      */
      combine =
        layers:
        let
          active = builtins.filter isActive layers;
          lastSet = name: lib.foldl' (acc: l: if l.${name} != null then l.${name} else acc) null active;
        in
        if active == [ ] then
          null
        else
          {
            lists = lib.filterAttrs (_: v: v != [ ]) (
              lib.genAttrs appendedLists (name: lib.concatMap (l: l.${name}) active)
            );
            hooks = lib.filterAttrs (_: v: v != "") (
              lib.genAttrs concatenatedHooks (
                name: lib.concatStringsSep "\n" (lib.filter (s: s != "") (map (l: l.${name}) active))
              )
            );
            env = lib.foldl' (acc: l: acc // l.env) { } active;
            single = lib.filterAttrs (_: v: v != null) (lib.genAttrs singleValues lastSet);
            dropDependencies = lib.any (l: l.dropDependencies or false) active;
            overrides = lib.concatMap (l: l.overrideBuildRustCrateArgs) active;
          };

      /*
        The combined settings of every crate, computed once per crate and
        variant: `normal`, `buildPlatform` (crates built to run during the
        build), `tests` (in the test graph) and `buildPlatformTests`.
        In order: the layers, their `buildPlatform` blocks, their
        `test.build` blocks.
      */
      combinedFor =
        cfg:
        lib.mapAttrs (
          packageId: _:
          let
            layers = layersFor cfg packageId;
            forBuildPlatform = map (l: l.buildPlatform) layers;
            forTests = map (l: l.test.build) layers;
          in
          {
            normal = combine layers;
            buildPlatform = combine (layers ++ forBuildPlatform);
            tests = combine (layers ++ forTests);
            buildPlatformTests = combine (layers ++ forBuildPlatform ++ forTests);
          }
        ) crates;

      combined = {
        target = combinedFor evaluations.target.config;
        build = combinedFor evaluations.build.config;
      };

      # The crates whose compilation the config changes, by package id.
      touches = lib.filterAttrs (
        _: c: c.normal != null || c.buildPlatform != null || c.tests != null
      ) combined.target;

      hasBuildPlatformSettings = lib.any (l: !(isNeutral l.buildPlatform)) (
        [
          config.allCrates
          config.localCrates
        ]
        ++ builtins.attrValues config.crates
      );

      # Applies combined settings (see `combine`) to `attrs`.
      applyCombined =
        attrs: c:
        let
          applied =
            attrs
            // lib.mapAttrs (name: value: (attrs.${name} or [ ]) ++ value) c.lists
            // lib.mapAttrs (
              name: value:
              lib.concatStringsSep "\n" (
                lib.filter (s: s != "") [
                  (attrs.${name} or "")
                  value
                ]
              )
            ) c.hooks
            // lib.optionalAttrs (c.env != { }) { env = (attrs.env or { }) // c.env; }
            // c.single
            // lib.optionalAttrs (c.single.lints or null == "cargo") {
              lints = throw "crate2nix: `lints = \"cargo\"` is not implemented in this prototype: Cargo.nix doesn't carry the `[lints]` tables yet.";
            }
            // lib.optionalAttrs c.dropDependencies {
              dependencies = [ ];
              buildDependencies = [ ];
              crateRenames = { };
            };
        in
        lib.foldl' (acc: f: acc // f acc) applied c.overrides;
    in
    {
      inherit
        config
        touches
        hasBuildPlatformSettings
        warnings
        ;

      apply =
        {
          packageId,
          forBuildPlatform,
          forTests,
          usesBuildPackages ? false,
        }:
        attrs:
        let
          variant =
            if forBuildPlatform && forTests then
              "buildPlatformTests"
            else if forBuildPlatform then
              "buildPlatform"
            else if forTests then
              "tests"
            else
              "normal";
          c = (if usesBuildPackages then combined.build else combined.target).${packageId}.${variant};
        in
        builtins.seq checked (if c == null then attrs else applyCombined attrs c);
    };
}
