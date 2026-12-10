{ lib, pkgs, crate2nix }:
let
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  local = name: attrs: crate name ({
    localCrate = { relativePath = "/${name}"; src = /fake/src; };
  } // attrs);
  crates = {
    "pkg_root" = local "root" {
      dependencies = [
        { name = "dep"; packageId = "pkg_dep"; }
        { name = "pm"; packageId = "pkg_pm"; }
        { name = "dep"; packageId = "pkg_dep2"; rename = "dep2"; }
      ];
      buildDependencies = [
        { name = "build_dep"; packageId = "pkg_build_dep"; }
      ];
    };
    "pkg_dep" = crate "dep" { version = "1.2.3"; };
    "pkg_dep2" = crate "dep" { version = "2.0.0-beta.1"; };
    "pkg_pm" = local "pm" { procMacro = true; };
    "pkg_build_dep" = crate "build_dep" { };
  };
  crate2nixWith = args: pkgs.callPackage ../default.nix ({
    inherit crates;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "pkg_root" ];
    # No profile flags for these crates, so that only the config's show.
    profilesFromCargoToml.release = { lto = true; strip = "none"; };
  } // args);
  # Returns the arguments passed to `buildRustCrate` instead of a derivation.
  buildRustCrateForPkgsFunc = _: attrs: attrs;
  # The `buildRustCrate` arguments of the crates, by role.
  builtWith =
    { runTests ? false, ... }@args:
    let
      root = ((crate2nixWith (builtins.removeAttrs args [ "runTests" ])).builtRustCratesWithFeatures {
        packageId = "pkg_root";
        features = [ "default" ];
        inherit buildRustCrateForPkgsFunc runTests;
      }).crates.pkg_root;
    in
    {
      inherit root;
      dep = builtins.elemAt root.dependencies 0;
      pm = builtins.elemAt root.dependencies 1;
      dep2 = builtins.elemAt root.dependencies 2;
      build_dep = builtins.head root.buildDependencies;
    };
  withModules = modules: builtWith { crate2nixConfigModules = modules; };
  attrOf = name: built: lib.mapAttrs (_: c: c.${name} or null) built;
  configLib = import ../config.nix { inherit lib; };
  fails = value: !(builtins.tryEval (builtins.deepSeq value value)).success;
in
{
  # Without modules, the config isn't evaluated, and nothing changes.
  testNoModules = {
    expr = {
      uses = (crate2nixWith { }).usesCrate2nixConfig;
      opts = attrOf "extraRustcOpts" (builtWith { });
    };
    expected = {
      uses = false;
      opts = { root = [ ]; dep = [ ]; pm = [ ]; dep2 = [ ]; build_dep = [ ]; };
    };
  };

  # A config without settings for a crate leaves its arguments as they are.
  testNeutralConfigChangesNothing = {
    expr = builtWith { crate2nixConfigModules = [{ crates.dep = { }; }]; } == builtWith { };
    expected = true;
  };

  # Layers in order: allCrates, localCrates, crates.<name>,
  # crates."<name>@<version>"; flags are appended in that order.
  testLayersAppendInOrder = {
    expr = attrOf "extraRustcOpts" (withModules [{
      allCrates.extraRustcOpts = [ "all" ];
      localCrates.extraRustcOpts = [ "local" ];
      crates.dep.extraRustcOpts = [ "dep" ];
      crates."dep@1".extraRustcOpts = [ "dep@1" ];
      crates."dep@1.2.3".extraRustcOpts = [ "dep@1.2.3" ];
      crates."dep@2".extraRustcOpts = [ "dep@2" ];
    }]);
    expected = {
      root = [ "all" "local" ];
      pm = [ "all" "local" ];
      dep = [ "all" "dep" "dep@1" "dep@1.2.3" ];
      dep2 = [ "all" "dep" "dep@2" ];
      build_dep = [ "all" ];
    };
  };

  # The crate config of `crateConfig` comes first, the profile's flags
  # before both.
  testAfterCrateConfig = {
    expr = (builtWith {
      crateConfig = { extraRustcOpts = [ "crateConfig" ]; };
      targetFeatures = [ "fma" ];
      crate2nixConfigModules = [{ allCrates.extraRustcOpts = [ "module" ]; }];
    }).root.extraRustcOpts;
    expected = [ "-C target-feature=+fma" "crateConfig" "module" ];
  };

  # Inputs are appended, too; modules get `pkgs`.
  testInputs = {
    expr = lib.mapAttrs (_: c: map (p: p.name) (c.buildInputs or [ ])) (withModules [
      ({ pkgs, ... }: { allCrates.buildInputs = [ pkgs.hello ]; })
      { crates.root.buildInputs = [ pkgs.jq ]; }
    ]);
    expected = {
      root = [ pkgs.hello.name pkgs.jq.name ];
      dep = [ pkgs.hello.name ];
      pm = [ pkgs.hello.name ];
      dep2 = [ pkgs.hello.name ];
      build_dep = [ pkgs.hello.name ];
    };
  };

  # Several modules merge: lists concatenate in module order, and
  # `mkForce` beats the more specific layer's value for single values only
  # within the same option.
  testModulesMerge = {
    expr =
      let
        built = withModules [
          { crates.root.extraRustcOpts = [ "first" ]; crates.root.capLints = "warn"; }
          { crates.root.extraRustcOpts = [ "second" ]; crates.root.capLints = lib.mkForce "deny"; }
        ];
      in
      { inherit (built.root) extraRustcOpts capLints; };
    expected = { extraRustcOpts = [ "first" "second" ]; capLints = "deny"; };
  };

  # Single values merge like options of the module system: different
  # values are a conflict unless priorities decide.
  testSingleValuesWithPriorities = {
    expr = attrOf "capLints" (withModules [{
      allCrates.capLints = lib.mkOverride 1100 "allow";
      localCrates.capLints = lib.mkDefault "warn";
      crates.dep.capLints = lib.mkDefault "deny";
      crates."dep@1".capLints = "forbid";
    }]);
    expected = {
      root = "warn";
      pm = "warn";
      dep = "forbid";
      dep2 = "deny";
      build_dep = "allow";
    };
  };

  # Equal values don't conflict.
  testEqualValues = {
    expr = (withModules [{
      allCrates.capLints = "warn";
      crates.root.capLints = "warn";
    }]).root.capLints;
    expected = "warn";
  };

  # Different values of the same priority are a conflict, in every layer
  # and block, also for a role that a crate isn't built in: all combinations
  # are merged up front.
  testConflicts = {
    expr = map (module: fails (withModules [ module ])) [
      { allCrates.capLints = "allow"; crates.root.capLints = "warn"; }
      { allCrates.buildPlatform.capLints = "allow"; crates.pm.capLints = "warn"; }
      { allCrates.env.A = "a"; localCrates.env.A = "b"; }
      # `dep` is never built for the build platform.
      { crates.dep.capLints = "warn"; crates.dep.buildPlatform.capLints = "deny"; }
      { localCrates.test.build.src = /fake/a; crates.root.src = /fake/b; }
      # No conflict: `build_dep` isn't local.
      { localCrates.capLints = "warn"; crates.build_dep.capLints = "deny"; }
    ];
    expected = [ true true true true true false ];
  };

  # The merged settings of every crate and variant, for inspection.
  testByCrate = {
    expr =
      let
        byCrate = (crate2nixWith {
          crate2nixConfigModules = [{
            allCrates.capLints = lib.mkDefault "allow";
            crates.pm.buildPlatform.capLints = "warn";
          }];
        }).crate2nixConfigResolved.byCrate;
      in
      {
        pm = lib.mapAttrs (_: s: s.capLints) byCrate."pm@1.0.0";
        dep = byCrate."dep@1.2.3".normal;
      };
    expected = {
      pm = { normal = "allow"; buildPlatform = "warn"; tests = "allow"; buildPlatformTests = "warn"; };
      dep = { capLints = "allow"; };
    };
  };

  # Environment variables merge by name.
  testEnv = {
    expr = attrOf "env" (withModules [{
      allCrates.env = { A = "all"; B = lib.mkDefault "all"; };
      crates.root.env.B = "root";
    }]);
    expected = {
      root = { A = "all"; B = "root"; };
      dep = { A = "all"; B = "all"; };
      pm = { A = "all"; B = "all"; };
      dep2 = { A = "all"; B = "all"; };
      build_dep = { A = "all"; B = "all"; };
    };
  };

  # `buildPlatform` applies to the crates that run during the build, after
  # the settings for both roles. They get derivations of their own also when
  # compiling natively (here with resolver "1").
  testBuildPlatform = {
    expr = attrOf "extraRustcOpts" (withModules [{
      allCrates.extraRustcOpts = [ "all" ];
      allCrates.buildPlatform.extraRustcOpts = [ "all.build" ];
      crates.pm.buildPlatform.extraRustcOpts = [ "pm.build" ];
    }]);
    expected = {
      root = [ "all" ];
      dep = [ "all" ];
      dep2 = [ "all" ];
      pm = [ "all" "all.build" "pm.build" ];
      build_dep = [ "all" "all.build" ];
    };
  };

  # `test.build` applies in the test graph only.
  testTestBuild = {
    expr =
      let
        modules = [{ localCrates.test.build.extraRustcOpts = [ "-C" "debug-assertions=on" ]; }];
      in
      {
        build = (builtWith { crate2nixConfigModules = modules; }).root.extraRustcOpts;
        test = (builtWith { crate2nixConfigModules = modules; runTests = true; }).root.extraRustcOpts;
      };
    expected = {
      build = [ ];
      test = [ "-C" "debug-assertions=on" ];
    };
  };

  # The other settings that are prototyped.
  testOtherSettings = {
    expr =
      let
        built = withModules [{
          crates.root = {
            nativeBuildInputs = [ pkgs.jq ];
            preBuild = "echo one";
            src = /fake/other;
            overrideBuildRustCrateArgs = attrs: { extraRustcOpts = attrs.extraRustcOpts ++ [ "hatch" ]; };
          };
          crates.dep.dropDependencies = true;
        }
          { crates.root.preBuild = "echo two"; }];
      in
      {
        inherit (built.root) preBuild src extraRustcOpts;
        nativeBuildInputs = map (p: p.name) built.root.nativeBuildInputs;
        depDependencies = built.dep.dependencies;
      };
    expected = {
      preBuild = "echo one\necho two";
      src = /fake/other;
      extraRustcOpts = [ "hatch" ];
      nativeBuildInputs = [ pkgs.jq.name ];
      depDependencies = [ ];
    };
  };

  # Keys must name crates of Cargo.nix.
  testUnknownCrate = {
    expr = fails (withModules [{ crates.unknown.extraRustcOpts = [ "x" ]; }]);
    expected = true;
  };

  testNoMatchingVersion = {
    expr = map (key: fails (withModules [{ crates.${key}.extraRustcOpts = [ "x" ]; }])) [
      "dep@3"
      "dep@1.3"
      "dep:1.2.3"
      "dep@x"
      "dep@1"
    ];
    expected = [ true true true true false ];
  };

  # The messages of key errors.
  testKeyErrors = {
    expr = configLib.keyErrors {
      inherit crates;
      config.crates = { roo = { }; "dep@3" = { }; "dep:1.2.3" = { }; dep = { }; };
    };
    expected = [
      "`crates.\"dep:1.2.3\"`: use `@` between name and version, e.g. `crates.\"dep@1.2.3\"`."
      "`crates.\"dep@3\"`: no version of `dep` in Cargo.nix matches `3`, it has 1.2.3, 2.0.0-beta.1."
      "`crates.\"roo\"`: there is no crate `roo` in Cargo.nix. Did you mean `root`?"
    ];
  };

  # Settings that aren't options, with a hint, and unknown options.
  testRejected = {
    expr = map (module: fails (withModules [ module ])) [
      { crates.dep.features = [ "x" ]; }
      { allCrates.useClippy = true; }
      { crates.root.buildPlatform.release = false; }
      { localCrates.test.build.codegenUnits = 1; }
      { allCrates.extraRustcOpts = [ "-C" "opt-level=3" ]; }
      { crates.dep.extraRustcOpts = [ "-Ccodegen-units=1" ]; }
      { allCrates.dropDependencies = true; }
      { crates.dep.noSuchOption = true; }
      { allCrates.extraRustcOpts = [ "-C" "debuginfo=1" ]; }
    ];
    expected = [ true true true true true true true true false ];
  };

  # Partial versions match like in `cargo pkgid`.
  testVersionMatches = {
    expr = map ({ spec, version }: configLib.versionMatches spec version) [
      { spec = "1"; version = "1.2.3"; }
      { spec = "1.2"; version = "1.2.3"; }
      { spec = "1.2.3"; version = "1.2.3"; }
      { spec = "1.2.3"; version = "1.2.3+build"; }
      { spec = "1.2"; version = "1.2.0-alpha"; }
      { spec = "1.2.0-alpha"; version = "1.2.0-alpha"; }
      { spec = "1.2.0"; version = "1.2.0-alpha"; }
      { spec = "1.20"; version = "1.2.0"; }
      { spec = "2"; version = "1.2.3"; }
    ];
    # Like cargo, a version without pre-release matches pre-releases.
    expected = [ true true true true true true true false false ];
  };

  # The crates that have settings of their own.
  testTouches = {
    expr = builtins.attrNames (
      (crate2nixWith {
        crate2nixConfigModules = [{ crates."dep@1".env.A = "a"; localCrates.capLints = "warn"; }];
      }).crate2nixConfigResolved.touches
    );
    expected = [ "pkg_dep" "pkg_pm" "pkg_root" ];
  };

  # With featureUnification = "workspace", the shared crate table applies it.
  testWorkspaceUnification = {
    expr = (
      (crate2nixWith {
        featureUnification = "workspace";
        buildRustCrateForPkgs = buildRustCrateForPkgsFunc;
        crate2nixConfigModules = [{ allCrates.extraRustcOpts = [ "x" ]; }];
      }).workspaceBuiltRustCrates.build.crates.pkg_root
    ).extraRustcOpts;
    expected = [ "x" ];
  };

  # And the shared crate table of `allWorkspaceMembers`, with the
  # build-platform crates split off.
  testBuiltRustCratesForRoots = {
    expr =
      let
        root = ((crate2nixWith {
          crate2nixConfigModules = [{ allCrates.buildPlatform.extraRustcOpts = [ "build" ]; }];
        }).builtRustCratesForRoots {
          packageIds = [ "pkg_root" ];
          features = [ "default" ];
          inherit buildRustCrateForPkgsFunc;
          runTests = false;
        }).pkg_root;
      in
      {
        root = root.extraRustcOpts;
        pm = (builtins.elemAt root.dependencies 1).extraRustcOpts;
      };
    expected = { root = [ ]; pm = [ "build" ]; };
  };

  # Arguments of Cargo.nix as options: a passed argument beats the modules
  # (also `mkForce`), the modules beat the argument's default.
  testArgumentPrecedence = {
    expr =
      let
        configWith = { passed, modules }: (configLib.evaluate {
          inherit pkgs;
          modules = modules ++ [
            (configLib.argumentsModule {
              values = { rootFeatures = [ "default" ]; featureUnification = "package"; cargoProfiles = { }; };
              inherit passed;
            })
          ];
        }).config;
        select = c: { inherit (c) rootFeatures featureUnification cargoProfiles; };
      in
      map select [
        (configWith { passed = { }; modules = [ ]; })
        (configWith {
          passed = { };
          modules = [
            { rootFeatures = [ "extra" ]; cargoProfiles.release.debug = 1; }
            { featureUnification = "workspace"; cargoProfiles.release.package.dep.opt-level = 1; }
          ];
        })
        (configWith {
          passed = { rootFeatures = true; };
          modules = [ ({ lib, ... }: { rootFeatures = lib.mkForce [ "extra" ]; }) ];
        })
      ];
    expected = [
      { rootFeatures = [ "default" ]; featureUnification = "package"; cargoProfiles = { }; }
      {
        rootFeatures = [ "extra" ];
        featureUnification = "workspace";
        cargoProfiles.release = { debug = 1; package.dep.opt-level = 1; };
      }
      { rootFeatures = [ "default" ]; featureUnification = "package"; cargoProfiles = { }; }
    ];
  };

  # Values are checked by the option types.
  testArgumentTypes = {
    expr = fails (configLib.evaluate {
      inherit pkgs;
      modules = [{ featureUnification = "everything"; }];
    }).config.featureUnification;
    expected = true;
  };

  # `callPackage` passes nixpkgs' crate overrides, which don't count as
  # passed.
  testNixpkgsDefaultCrateOverrides = {
    expr = map (configLib.isNixpkgsDefaultCrateOverrides pkgs) [
      pkgs.defaultCrateOverrides
      (pkgs.defaultCrateOverrides // { my_crate = _: { }; })
    ];
    expected = [ true false ];
  };

  # `baseConfig` chooses defaults: they beat the arguments' defaults, any
  # module beats them (also `mkDefault`), and passed arguments win.
  testBaseConfig = {
    expr =
      let
        configWith = { passed ? { }, modules }: (configLib.evaluate {
          inherit pkgs;
          modules = modules ++ [
            (configLib.argumentsModule {
              values = {
                featureUnification = "package";
                applyCargoProfiles = null;
                cargoProfileDefaults = false;
                dotCargoConfig = null;
              };
              inherit passed;
            })
          ];
        }).config;
        select = c: {
          inherit (c) featureUnification applyCargoProfiles cargoProfileDefaults dotCargoConfig;
          # The layers are unmerged modules: evaluate `localCrates` on its own.
          capLints = (configLib.evaluateLayer pkgs c.localCrates).config.capLints;
          tests = (configLib.evaluateLayer pkgs c.localCrates).config.checks.tests.enable or null;
        };
      in
      map select [
        (configWith { modules = [ ]; })
        (configWith { modules = [{ baseConfig = "0.16"; }]; })
        (configWith { modules = [{ baseConfig = "0.16-workspace"; }]; })
        (configWith {
          modules = [
            ({ lib, ... }: {
              baseConfig = "0.16-workspace";
              featureUnification = lib.mkDefault "package";
              localCrates.capLints = "deny";
            })
          ];
        })
        (configWith {
          passed = { dotCargoConfig = true; };
          modules = [{ baseConfig = "0.16"; }];
        })
      ];
    expected = [
      { featureUnification = "package"; applyCargoProfiles = null; cargoProfileDefaults = false; dotCargoConfig = null; capLints = null; tests = null; }
      { featureUnification = "package"; applyCargoProfiles = true; cargoProfileDefaults = true; dotCargoConfig = true; capLints = "warn"; tests = true; }
      { featureUnification = "workspace"; applyCargoProfiles = true; cargoProfileDefaults = true; dotCargoConfig = true; capLints = "warn"; tests = true; }
      { featureUnification = "package"; applyCargoProfiles = true; cargoProfileDefaults = true; dotCargoConfig = true; capLints = "deny"; tests = true; }
      # An explicitly passed argument (here `dotCargoConfig = null`) beats
      # the base config.
      { featureUnification = "package"; applyCargoProfiles = true; cargoProfileDefaults = true; dotCargoConfig = null; capLints = "warn"; tests = true; }
    ];
  };

  # The crate settings of a base config reach the crates.
  testBaseConfigAppliesToCrates = {
    expr = attrOf "capLints" (withModules [{ baseConfig = "0.16"; }]);
    expected = { root = "warn"; pm = "warn"; dep = null; dep2 = null; build_dep = null; };
  };

  testUnknownBaseConfig = {
    expr = fails (configLib.evaluate { inherit pkgs; modules = [{ baseConfig = "0.99"; }]; }).config.baseConfig;
    expected = true;
  };

  # `dependencyCrates` applies to every crate that isn't local, and with
  # `localCrates` covers each crate once.
  testDependencyCrates = {
    expr = attrOf "extraRustcOpts" (withModules [{
      allCrates.extraRustcOpts = [ "all" ];
      localCrates.extraRustcOpts = [ "local" ];
      dependencyCrates.extraRustcOpts = [ "dependency" ];
      dependencyCrates.buildPlatform.extraRustcOpts = [ "dependency.build" ];
      crates.dep.extraRustcOpts = [ "dep" ];
    }]);
    expected = {
      root = [ "all" "local" ];
      pm = [ "all" "local" ];
      dep = [ "all" "dependency" "dep" ];
      dep2 = [ "all" "dependency" "dep" ];
      build_dep = [ "all" "dependency" "dependency.build" ];
    };
  };

  # A typical use: no lints for dependencies, warnings for local crates,
  # without conflicts.
  testDependencyCratesCapLints = {
    expr = attrOf "capLints" (withModules [{
      localCrates.capLints = "warn";
      dependencyCrates.capLints = "allow";
    }]);
    expected = { root = "warn"; pm = "warn"; dep = "allow"; dep2 = "allow"; build_dep = "allow"; };
  };

  # Each layer on its own, before merging, for inspection.
  testLayers = {
    expr =
      let
        layers = (crate2nixWith {
          crate2nixConfigModules = [{
            allCrates.capLints = lib.mkDefault "allow";
            crates."dep@1".env.A = "a";
          }];
        }).crate2nixConfigResolved.layers;
      in
      {
        all = layers.allCrates.capLints;
        local = layers.localCrates.capLints;
        dep = layers.crates."dep@1".env;
      };
    expected = { all = "allow"; local = null; dep = { A = "a"; }; };
  };

  # Lists from several modules concatenate; a priority replaces them.
  testRootFeaturesConcatenateOrReplace = {
    expr =
      let
        rootFeaturesWith = modules: (configLib.evaluate {
          inherit pkgs;
          modules = modules ++ [
            (configLib.argumentsModule { values.rootFeatures = [ "default" ]; passed = { }; })
          ];
        }).config.rootFeatures;
      in
      # The module system doesn't promise an order between modules: sorted.
      map (fs: lib.sort (a: b: a < b) fs)
        (map rootFeaturesWith [
          [{ rootFeatures = [ "a" ]; } { rootFeatures = [ "b" ]; }]
          [{ rootFeatures = [ "a" ]; } ({ lib, ... }: { rootFeatures = lib.mkForce [ "b" ]; })]
        ])
      # `mkBefore`/`mkAfter` order them.
      ++ [ (rootFeaturesWith [{ rootFeatures = [ "a" ]; } ({ lib, ... }: { rootFeatures = lib.mkAfter [ "b" ]; })]) ];
    expected = [ [ "a" "b" ] [ "b" ] [ "a" "b" ] ];
  };

  # In JSON mode, base configs leave out what it can't apply: profiles and
  # feature unification.
  testBaseConfigsInJsonMode = {
    expr =
      let
        evaluated = baseConfig: format: configLib.evaluate {
          inherit pkgs;
          modules = [{ inherit baseConfig format; }];
        };
        summary = e: {
          profiles = e.options.applyCargoProfiles.isDefined;
          featureUnification = e.options.featureUnification.isDefined;
          dotCargoConfig = e.config.dotCargoConfig;
          capLints = (configLib.evaluateLayer pkgs e.config.localCrates).config.capLints;
        };
      in
      map (args: summary (evaluated args.baseConfig args.format)) [
        { baseConfig = "0.16-workspace"; format = "nix"; }
        { baseConfig = "0.16-workspace"; format = "json"; }
      ];
    expected = [
      { profiles = true; featureUnification = true; dotCargoConfig = true; capLints = "warn"; }
      { profiles = false; featureUnification = false; dotCargoConfig = true; capLints = "warn"; }
    ];
  };
}
