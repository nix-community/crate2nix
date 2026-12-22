# `devInputs`: which inputs and environment variables it has, and what
# happens when crates disagree. See `dev_inputs` in tests.nix for shells
# that cargo runs in.
{ pkgs, lib, ... }:
let
  cargoNixLib = import ../lib.nix;

  # A root crate `app` with a dependency, a build dependency (with one of its
  # own) and a dev-dependency, and a member `tool` with a dependency that `app`
  # doesn't have. `shared` is a dependency for both platforms.
  crates =
    let
      crate = name: attrs: {
        crateName = name;
        version = "1.0.0";
        edition = "2021";
        sha256 = lib.fakeSha256;
        # Attributes of the crate in Cargo.nix are never variables.
        links = name;
      } // attrs;
      member = name: attrs: removeAttrs (crate name ({ localCrate = "/${name}"; } // attrs)) [ "sha256" ];
    in
    {
      app = member "app" {
        dependencies = [ "dep" "shared" ];
        buildDependencies = [ "generator" ];
        devDependencies = [ "dev" ];
      };
      tool = member "tool" { dependencies = [ "tool-dep" ]; };
      dep = crate "dep" { };
      shared = crate "shared" { };
      generator = crate "generator" { dependencies = [ "shared" ]; };
      dev = crate "dev" { };
      tool-dep = crate "tool-dep" { };
    };

  cargoNixWith = { config ? { }, overrides ? { }, pkgs' ? pkgs }: cargoNixLib.cargoNix {
    cargoNixArgs = { };
    args = {
      pkgs = pkgs';
      inherit lib;
      inherit (pkgs') fetchurl stdenv;
      buildRustCrateForPkgs = p: p.buildRustCrate;
      defaultCrateOverrides = pkgs'.defaultCrateOverrides // overrides;
      rootFeatures = [ "default" ];
      strictDeprecation = false;
      targetFeatures = [ ];
      extraTargetFlags = { };
      release = true;
      crate2nixConfig = config;
      crate2nixConfigFile = null;
    };
    # Any directory: nothing is built.
    localCratesSrc = _: ./dotCargoConfig;
    resolverVersion = "2";
    rootPackageId = "app";
    workspaceMembers = { app = "app"; tool = "tool"; };
    profilesFromCargoToml = {
      dev = { };
      release = { };
      test.inherits = "dev";
      bench.inherits = "release";
    };
    dotCargoConfigDirs = [ ];
    cargoMetadataFeatureOptions = [ ];
    inherit crates;
  };

  # A package that is only a name, to find it among the inputs.
  fake = name: pkgs.writeText name "";
  fakesIn = inputs: lib.sort lib.lessThan (builtins.filter (lib.hasPrefix "fake-") (map (i: i.name) inputs));
  inputsOf = drv: {
    native = fakesIn drv.nativeBuildInputs;
    build = fakesIn drv.buildInputs;
  };
  # The variables of the tests all start with `V_`.
  envOf = lib.filterAttrs (name: _: lib.hasPrefix "V_" name);
  fails = value: !(builtins.tryEval (builtins.seq value true)).success;

  # Each crate has a library with its name.
  libraries = {
    crates = lib.mapAttrs (name: _: { buildInputs = [ (fake "fake-${name}") ]; }) crates;
  };
  rootOf = args: (cargoNixWith args).rootCrate.devInputs;
  allOf = args: (cargoNixWith args).allWorkspaceMembersDevInputs;
in
{
  testCratesOfRoot = {
    expr = fakesIn (rootOf { config = libraries; }).buildInputs;
    expected = [ "fake-app" "fake-dep" "fake-dev" "fake-generator" "fake-shared" ];
  };

  testCratesOfMember = {
    expr = fakesIn (cargoNixWith { config = libraries; }).workspaceMembers.tool.devInputs.buildInputs;
    expected = [ "fake-tool" "fake-tool-dep" ];
  };

  testCratesOfWorkspace = {
    expr = lib.genAttrs [ "package" "workspace" ] (featureUnification:
      fakesIn (allOf { config = [ libraries { inherit featureUnification; } ]; }).buildInputs);
    expected = lib.genAttrs [ "package" "workspace" ] (_:
      map (name: "fake-${name}") (builtins.attrNames crates));
  };

  # As in the build, the dependencies of a workspace-hack crate don't count.
  testDropDependencies = {
    expr = fakesIn (rootOf { config = [ libraries { crates.generator.dropDependencies = true; crates.app.dropDependencies = true; } ]; }).buildInputs;
    expected = [ "fake-app" ];
  };

  # Without any crate2nixConfig, the crate overrides (nixpkgs' or those
  # passed) and the toolchain.
  testWithoutConfig = {
    expr =
      let drv = rootOf { overrides.dep = _: { nativeBuildInputs = [ (fake "fake-tool") ]; propagatedBuildInputs = [ (fake "fake-lib") ]; }; };
      in inputsOf drv // {
        toolchain = lib.all (tool: lib.elem tool drv.nativeBuildInputs) [ pkgs.rustc pkgs.cargo ];
        jq = lib.any (i: i.pname or null == "jq") drv.nativeBuildInputs;
      };
    expected = { native = [ "fake-tool" ]; build = [ "fake-lib" ]; toolchain = true; jq = false; };
  };

  # A crate override replaces the attributes of the crate, but not the
  # inputs of the config, as in the build.
  testInputsOfConfigAndOverride = {
    expr = inputsOf (rootOf {
      overrides.dep = _: { buildInputs = [ (fake "fake-override") ]; };
      config.crates.dep = {
        buildInputs = [ (fake "fake-config") ];
        nativeBuildInputs = [ (fake "fake-native") ];
        devInputs.inputs = [ (fake "fake-shell") ];
      };
    });
    expected = { native = [ "fake-native" ]; build = [ "fake-config" "fake-override" "fake-shell" ]; };
  };

  testInputsAreUnique = {
    expr = fakesIn (rootOf { config.allCrates.buildInputs = [ (fake "fake-one") ]; }).buildInputs;
    expected = [ "fake-one" ];
  };

  testToolchainOption = {
    expr =
      let toolchain = fake "fake-toolchain"; in
      fakesIn (rootOf { config.toolchain.package = _: toolchain; }).nativeBuildInputs;
    expected = [ "fake-toolchain" ];
  };

  # Variables of the config, of crate overrides (attributes or `env`) and of
  # `overrideBuildRustCrateArgs`, but no other attributes that these set.
  testVariables = {
    expr =
      let
        drv = rootOf {
          overrides.dep = attrs: {
            V_ATTRIBUTE = true;
            V_FALSE = false;
            V_NULL = null;
            V_REPLACED = "override";
            V_LIST = [ "a" 1 ];
            V_CRATE = attrs.crateName;
            env.V_NESTED = 1;
            version = "2.0.0";
            description = "dep";
            extraLinkFlags = [ "-L/lib" ];
            preBuild = "exit 1";
            dontStrip = true;
            hardeningDisable = [ "all" ];
            passthru.V_PASSTHRU = "no";
          };
          config.crates.dep = {
            env = { V_CONFIG = "config"; V_REPLACED = "config"; };
            overrideBuildRustCrateArgs = attrs: { V_ARGS = "args ${attrs.version}"; };
          };
        };
      in
      envOf drv // {
        others = lib.filterAttrs (_: v: v != "" && v != null && v != [ ])
          (builtins.intersectAttrs { description = null; dontStrip = null; preBuild = null; extraLinkFlags = null; links = null; } drv);
      };
    expected = {
      V_ATTRIBUTE = "1";
      V_FALSE = "";
      V_REPLACED = "override";
      V_LIST = "a 1";
      V_CRATE = "dep";
      V_NESTED = "1";
      V_CONFIG = "config";
      V_ARGS = "args 1.0.0";
      others = { };
    };
  };

  # The settings for the tests, which cargo builds in the shell, count.
  testVariablesOfTestBuild = {
    expr = envOf (rootOf {
      config = {
        crates.app.test.build.env.V_TEST = "test";
        crates.dep.env.V_DEP = lib.mkDefault "build";
        crates.dep.test.build.env.V_DEP = "test";
      };
    });
    expected = { V_TEST = "test"; V_DEP = "test"; };
  };
  testInputsOfTestBuild = {
    expr = inputsOf (rootOf {
      config = {
        crates.app.test.build.buildInputs = [ (fake "fake-app-test") ];
        crates.dep.test.build.nativeBuildInputs = [ (fake "fake-dep-test") ];
      };
    });
    expected = { native = [ "fake-dep-test" ]; build = [ "fake-app-test" ]; };
  };

  testShellVariablesWin = {
    expr = envOf (rootOf {
      overrides.dep = _: { V_OVERRIDE = "build"; };
      config.crates.dep = {
        env = { V_CONFIG = "build"; V_REMOVED = "build"; };
        devInputs.env = { V_CONFIG = "shell"; V_OVERRIDE = "shell"; V_REMOVED = null; V_NEW = 1; };
      };
    });
    expected = { V_CONFIG = "shell"; V_OVERRIDE = "shell"; V_NEW = "1"; };
  };

  testConflictFails = {
    expr = fails (rootOf { config = { crates.dep.env.V = "1"; crates.dev.env.V = "2"; }; }).drvPath;
    expected = true;
  };

  testConflictWithCrateOverrideFails = {
    expr = fails (rootOf { overrides.dep = _: { V = "1"; }; config.crates.dev.env.V = "2"; }).drvPath;
    expected = true;
  };

  # Not between crates that aren't in the same shell, and not for equal
  # values.
  testNoConflict = {
    expr =
      let
        cargoNix = cargoNixWith {
          config = { crates.dep.env.V_A = "1"; crates.dev.env.V_A = 1; crates.tool.env.V_A = "2"; };
        };
      in
      {
        root = envOf cargoNix.rootCrate.devInputs;
        tool = envOf cargoNix.workspaceMembers.tool.devInputs;
        all = fails cargoNix.allWorkspaceMembersDevInputs.drvPath;
      };
    expected = { root = { V_A = "1"; }; tool = { V_A = "2"; }; all = true; };
  };

  testConflictResolved =
    let
      with' = module: envOf (rootOf { config = [{ crates.dep.env.V_A = "1"; crates.dev.env.V_A = "2"; } module]; });
    in
    {
      expr = {
        forAll = with' { allCrates.devInputs.env.V_A = "3"; };
        leftOut = with' { crates.dep.devInputs.env.V_A = null; };
        sameValue = with' { crates.dep.devInputs.env.V_A = "2"; };
        disabled = with' { crates.dep.devInputs.enable = false; };
      };
      expected = {
        forAll = { V_A = "3"; };
        leftOut = { V_A = "2"; };
        sameValue = { V_A = "2"; };
        disabled = { V_A = "2"; };
      };
    };

  # As for the other settings, layers conflict unless a priority decides.
  testLayersConflict = {
    expr =
      let
        env = value: envOf (rootOf { config = { allCrates.devInputs.env.V_A = value; crates.dep.devInputs.env.V_A = "2"; }; });
      in
      {
        same = env "2";
        different = fails (builtins.deepSeq (env "1") null);
        # `V_A` is "2" for `dep`, but "1" for the other crates.
        priority = fails (builtins.deepSeq (env (lib.mkDefault "1")) null);
      };
    expected = { same = { V_A = "2"; }; different = true; priority = true; };
  };

  testEnable = {
    expr =
      let
        drv = rootOf {
          config = [
            libraries
            {
              dependencyCrates.devInputs.enable = lib.mkDefault false;
              crates.dep.devInputs.enable = true;
              crates.dev = { env.V_DEV = "1"; devInputs.env.V_DEV2 = "1"; devInputs.inputs = [ (fake "fake-disabled") ]; };
            }
          ];
        };
      in
      inputsOf drv // { env = envOf drv; };
    expected = { native = [ ]; build = [ "fake-app" "fake-dep" ]; env = { }; };
  };

  # `buildPlatform` and `targetPlatform`: `shared` is built in both roles.
  testRoles = {
    expr = envOf (rootOf {
      config = {
        allCrates.buildPlatform.devInputs.env.V_BUILD = "build";
        crates.shared.targetPlatform.devInputs.env.V_TARGET = "target";
        # Only in one role: nothing of the other.
        crates.generator.targetPlatform.devInputs.env.V_NONE = "none";
        crates.dep.buildPlatform.devInputs.env.V_NONE = "none";
      };
    });
    expected = { V_BUILD = "build"; V_TARGET = "target"; };
  };

  testRolesConflict = {
    expr = fails (rootOf { config.crates.shared = { buildPlatform.env.V = "1"; targetPlatform.env.V = "2"; }; }).drvPath;
    expected = true;
  };

  # The settings for the shell change no build.
  testBuildsStayTheSame = {
    expr =
      let
        buildsOf = config:
          let cargoNix = cargoNixWith { inherit config; };
          in map (d: d.drvPath) [ cargoNix.rootCrate.build cargoNix.rootCrate.testBuildOnly cargoNix.allWorkspaceMembers ];
        # Even where they conflict.
        settings = {
          allCrates.devInputs = { inputs = [ pkgs.hello ]; env.V = "1"; };
          crates.dep.devInputs = { enable = false; env.V = "2"; };
          crates.shared.buildPlatform.devInputs.env.W = "3";
        };
      in
      buildsOf [{ crates.dep.env.X = "x"; } settings] == buildsOf { crates.dep.env.X = "x"; };
    expected = true;
  };

  testInvalidSettings = {
    expr = lib.mapAttrs (_: config: fails (rootOf { inherit config; }).drvPath) {
      typo = { crates.dep.devInputs.inputz = [ ]; };
      typoInRole = { crates.dep.buildPlatform.devInputs.inputz = [ ]; };
      ofTestBuild = { crates.dep.test.build.devInputs.enable = false; };
      noVariable = { crates.dep.devInputs.env.buildInputs = "x"; };
      invalidName = { crates.dep.devInputs.env."A-B" = "x"; };
      valid = { crates.dep.devInputs.env.A_B = "x"; };
    };
    expected = {
      typo = true;
      typoInRole = true;
      ofTestBuild = true;
      noVariable = true;
      invalidName = true;
      valid = false;
    };
  };

  # The inputs of the crates that run during the build are for the build
  # platform.
  testCross = {
    expr =
      let
        drv = rootOf {
          pkgs' = pkgs.pkgsCross.${if pkgs.stdenv.hostPlatform.isAarch64 then "gnu64" else "aarch64-multiplatform"};
          config = { pkgs, ... }: {
            allCrates.buildInputs = [ (pkgs.writeText "fake-${pkgs.stdenv.hostPlatform.parsed.cpu.name}" "") ];
            crates.dep.devInputs.inputs = [ (fake "fake-dep") ];
            crates.generator.devInputs.inputs = [ (fake "fake-generator") ];
          };
        };
        rename = lib.replaceStrings
          (if pkgs.stdenv.hostPlatform.isAarch64 then [ "aarch64" "x86_64" ] else [ "x86_64" "aarch64" ])
          [ "build" "target" ];
      in
      lib.mapAttrs (_: names: lib.sort lib.lessThan (map rename names)) (inputsOf drv);
    expected = {
      native = [ "fake-build" "fake-generator" ];
      build = [ "fake-dep" "fake-target" ];
    };
  };
}
