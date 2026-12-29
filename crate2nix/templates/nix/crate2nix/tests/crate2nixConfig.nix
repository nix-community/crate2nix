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
      # The `[lints]` of its Cargo.toml, for `lints = "cargo"`.
      cargoLints = {
        rust.unsafe_code = "forbid";
        clippy.all = { level = "warn"; priority = -1; };
        rustdoc.broken_intra_doc_links = "deny";
      };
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
  crate2nixWith = args: pkgs.callPackage ./cargoNixInternal.nix ({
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

  # The flags of the target features come before those of the modules.
  testAfterTargetFeatures = {
    expr = (builtWith {
      targetFeatures = [ "fma" ];
      crate2nixConfigModules = [{ allCrates.extraRustcOpts = [ "module" ]; }];
    }).root.extraRustcOpts;
    expected = [ "-C target-feature=+fma" "module" ];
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

  # Layers can be modules with arguments, too, also next to plain ones.
  testLayerFunctions = {
    expr = lib.mapAttrs (_: c: map (p: p.name) (c.buildInputs or [ ])) (withModules [
      {
        allCrates = { pkgs, ... }: { buildInputs = [ pkgs.hello ]; };
        localCrates = { pkgs, lib, ... }: { buildInputs = lib.optional true pkgs.jq; };
        dependencyCrates = { pkgs, ... }: { buildInputs = [ pkgs.ripgrep ]; };
        crates.root = { pkgs, ... }: { buildInputs = [ pkgs.fd ]; };
      }
      { crates.root.buildInputs = [ pkgs.tree ]; }
    ]);
    expected = {
      root = [ pkgs.hello.name pkgs.jq.name pkgs.fd.name pkgs.tree.name ];
      dep = [ pkgs.hello.name pkgs.ripgrep.name ];
      pm = [ pkgs.hello.name pkgs.jq.name ];
      dep2 = [ pkgs.hello.name pkgs.ripgrep.name ];
      build_dep = [ pkgs.hello.name pkgs.ripgrep.name ];
    };
  };

  # A module that sets the argument `pkgs` sets it for the layers as well.
  testLayerFunctionsWithOtherPkgs = {
    expr = (withModules [
      { _module.args.pkgs = { name = "other"; }; }
      { crates.root = { pkgs, ... }: { extraRustcOpts = [ pkgs.name ]; }; }
    ]).root.extraRustcOpts;
    expected = [ "other" ];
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

  # `lints = "cargo"`: the rust and clippy lints of the crate's `[lints]`;
  # local crates without them get none.
  testLintsCargo = {
    expr = attrOf "lints" (withModules [{ localCrates.lints = "cargo"; }]);
    expected = {
      root = {
        rust.unsafe_code = "forbid";
        clippy.all = { level = "warn"; priority = -1; };
      };
      # No `lints` at all, not `{ }`.
      pm = null;
      dep = null;
      dep2 = null;
      build_dep = null;
    };
  };

  # Tables of several layers merge by tool and lint.
  testLintsTables = {
    expr = (withModules [{
      allCrates.lints.rust.unused = "allow";
      crates.root.lints.clippy.all = { level = "warn"; priority = -1; };
    }]).root.lints;
    expected = {
      rust.unused = "allow";
      clippy.all = { level = "warn"; priority = -1; };
    };
  };

  # A table and "cargo" conflict unless a priority decides; an unknown
  # level is an error.
  testLintsConflicts = {
    expr = map (module: fails (withModules [ module ])) [
      { localCrates.lints = "cargo"; crates.root.lints.rust.unused = "allow"; }
      { localCrates.lints = lib.mkDefault "cargo"; crates.root.lints.rust.unused = "allow"; }
      { crates.root.lints.rust.unused = "loud"; }
    ];
    expected = [ true false true ];
  };

  # Conflicts within lints tables and unknown levels are errors up front,
  # like those of other settings, not only when the lints are read.
  testLintsConflictsUpFront = {
    expr = map (module: !(builtins.tryEval (withModules [ module ]).root.crateName).success) [
      { allCrates.lints.rust.unused = "allow"; crates.root.lints.rust.unused = "deny"; }
      { crates.dep.buildPlatform.lints.rust.unused = "loud"; }
    ];
    expected = [ true true ];
  };

  # The `[lints]` of Cargo.nix never reach `buildRustCrate` themselves, and
  # without `lints` there are none.
  testLintsNotByDefault = {
    expr = map (built: { cargoLints = built.root ? cargoLints; lints = built.root ? lints; }) [
      (builtWith { })
      (withModules [{ localCrates.capLints = "warn"; }])
      (withModules [{ localCrates.lints = "cargo"; }])
    ];
    expected = [
      { cargoLints = false; lints = false; }
      { cargoLints = false; lints = false; }
      { cargoLints = false; lints = true; }
    ];
  };

  # `checks.<name>.enable` merges per crate like the settings; `null` is
  # `false`.
  testChecksFor =
    let
      checksFor = modules: id: lib.mapAttrs (_: check: check.enable) ((crate2nixWith { crate2nixConfigModules = modules; }).crate2nixConfigResolved.checksFor id);
    in
    {
      expr = {
        none = checksFor [{ localCrates.capLints = "warn"; }] "pkg_root";
        local = checksFor [{ localCrates.checks.tests.enable = true; }] "pkg_root";
        dependency = checksFor [{ localCrates.checks.tests.enable = true; }] "pkg_dep";
        byKey = checksFor [{
          localCrates.checks.tests.enable = lib.mkDefault true;
          crates.root.checks.tests.enable = false;
        }] "pkg_root";
        otherLocal = checksFor [{
          localCrates.checks.tests.enable = lib.mkDefault true;
          crates.root.checks.tests.enable = false;
        }] "pkg_pm";
      };
      expected = {
        none = { tests = false; doctests = false; docs = false; clippy = false; fmt = false; testTargets = false; examples = false; benches = false; };
        local = { tests = true; doctests = false; docs = false; clippy = false; fmt = false; testTargets = false; examples = false; benches = false; };
        dependency = { tests = false; doctests = false; docs = false; clippy = false; fmt = false; testTargets = false; examples = false; benches = false; };
        byKey = { tests = false; doctests = false; docs = false; clippy = false; fmt = false; testTargets = false; examples = false; benches = false; };
        otherLocal = { tests = true; doctests = false; docs = false; clippy = false; fmt = false; testTargets = false; examples = false; benches = false; };
      };
    };

  # `test.run`: merged across the layers like the settings: lists in layer
  # order, single values by priority; unknown kinds are errors.
  testTestRunFor =
    let
      runFor = modules: (crate2nixWith { crate2nixConfigModules = modules; }).crate2nixConfigResolved.testRunFor "pkg_root";
      merged = runFor [{
        allCrates.test.run."*".flags = [ "--a" ];
        localCrates.test.run."*".flags = [ "--b" ];
        localCrates.test.run.lib."*".env.X = lib.mkDefault "default";
        crates.root.test.run.lib."*".env.X = "root";
        crates.root.test.run.integration.api.enable = false;
      }];
    in
    {
      expr = {
        none = runFor [ ];
        flags = merged."*".flags;
        env = merged.lib."*".env;
        api = merged.integration.api.enable;
        otherCrate = ((crate2nixWith { crate2nixConfigModules = [{ crates.root.test.run."*".flags = [ "--x" ]; }]; }).crate2nixConfigResolved.testRunFor "pkg_dep")."*".flags;
        conflict = (builtins.tryEval (builtins.deepSeq (runFor [{
          localCrates.test.run."*".env.X = "a";
          crates.root.test.run."*".env.X = "b";
        }])."*".env
          null)).success;
        unknownKind = (builtins.tryEval (withModules [{ localCrates.test.run.unit."*".flags = [ ]; }]).root.crateName).success;
        # Priorities on single options merge across layers ...
        leafPriority = (runFor [{
          allCrates.test.run."*".env = { X = lib.mkDefault "a"; Y = "y"; };
          crates.root.test.run."*".env.X = "b";
        }])."*".env;
        # ... a priority on a block applies to the whole block, as for
        # submodules: a definition with a higher priority replaces it.
        # A runner: one definition, unless a priority decides; only for a
        # single target, not for the doctests.
        runner = builtins.isFunction (runFor [{ crates.root.test.run.integration.api.runner = { runScript, ... }: runScript; }]).integration.api.runner;
        runnerConflict = (builtins.tryEval (runFor [{
          localCrates.test.run.integration.api.runner = { runScript, ... }: runScript;
          crates.root.test.run.integration.api.runner = { defaultRunner, ... }: defaultRunner;
        }]).integration.api.runner).success;
        runnerPriority = builtins.isFunction (runFor [{
          localCrates.test.run.integration.api.runner = lib.mkDefault ({ runScript, ... }: runScript);
          crates.root.test.run.integration.api.runner = { defaultRunner, ... }: defaultRunner;
        }]).integration.api.runner;
        runnerMisplaced = map (m: (builtins.tryEval (builtins.seq (runFor [ m ]) null)).success) [
          { localCrates.test.run."*".runner = _: null; }
          { localCrates.test.run.bins."*".runner = _: null; }
          { localCrates.test.run.doc.root.runner = _: null; }
        ];
        blockPriority = (runFor [{
          allCrates.test.run = lib.mkDefault { "*".flags = [ "--a" ]; };
          crates.root.test.run."*".flags = [ "--b" ];
        }])."*".flags;
      };
      expected = {
        runner = true;
        runnerConflict = false;
        runnerPriority = true;
        runnerMisplaced = [ false false false ];
        none = {
          "*" = { enable = null; inputs = [ ]; env = { }; flags = [ ]; preRun = ""; postRun = ""; runner = null; };
          lib = { };
          bins = { };
          integration = { };
          doc = { };
        };
        flags = [ "--a" "--b" ];
        env = { X = "root"; };
        api = false;
        otherCrate = [ ];
        conflict = false;
        unknownKind = false;
        leafPriority = { X = "b"; Y = "y"; };
        blockPriority = [ "--b" ];
      };
    };

  # `checks.clippy.args`: `-Dwarnings` by default, replaced by a definition.
  testClippyArgs =
    let
      args = modules: ((crate2nixWith { crate2nixConfigModules = modules; }).crate2nixConfigResolved.checksFor "pkg_root").clippy.args;
    in
    {
      expr = {
        default = args [{ localCrates.checks.clippy.enable = true; }];
        replaced = args [{ localCrates.checks.clippy.args = [ "-Wclippy::pedantic" ]; }];
        byKey = args [{
          localCrates.checks.clippy.args = lib.mkDefault [ "-Dwarnings" "-Wclippy::pedantic" ];
          crates.root.checks.clippy.args = [ ];
        }];
      };
      expected = {
        default = [ "-Dwarnings" ];
        replaced = [ "-Wclippy::pedantic" ];
        byKey = [ ];
      };
    };

  # Different values of `checks.<name>.enable` conflict, up front; unknown
  # checks are errors.
  testChecksErrors = {
    expr = map (module: !(builtins.tryEval (withModules [ module ]).root.crateName).success) [
      { localCrates.checks.tests.enable = true; crates.root.checks.tests.enable = false; }
      { localCrates.checks.nextest.enable = true; }
      { localCrates.checks.tests.enabled = true; }
      { localCrates.checks.tests.enable = lib.mkDefault true; crates.root.checks.tests.enable = false; }
    ];
    expected = [ true true true false ];
  };

  # Checks of the config itself, `checks.<name>.check`: `enable` and `check`
  # merge across the layers like the options of the built-in checks, also in
  # different layers and with priorities.
  testCustomChecks =
    let
      enabled = module:
        let
          checks = (crate2nixWith { crate2nixConfigModules = [ module ]; }).crate2nixConfigResolved.checksFor "pkg_root";
        in
        lib.mapAttrs (_: check: check.enable) (lib.filterAttrs (_: check: check ? check) checks);
    in
    {
      expr = map enabled [
        ({ mkCheck, ... }: { localCrates.checks.help.check = mkCheck { script = _: "true"; }; })
        ({ mkCheck, ... }: { localCrates.checks.help = { enable = true; check = mkCheck { script = _: "true"; }; }; })
        ({ mkCheck, ... }: {
          localCrates.checks.help = { enable = lib.mkDefault true; check = mkCheck { script = _: "true"; }; };
          crates.root.checks.help.enable = false;
        })
        ({ mkCheck, ... }: {
          allCrates.checks.help.check = mkCheck { script = _: "true"; };
          crates.root.checks.help.enable = true;
        })
        # In a function as a layer, too.
        { crates.root = { mkCheck, ... }: { checks.help = { enable = true; check = mkCheck { script = _: "true"; }; }; }; }
        { localCrates.checks.tests.enable = true; }
      ];
      expected = [{ help = false; } { help = true; } { help = false; } { help = true; } { help = true; } { }];
    };

  testCustomChecksErrors = {
    expr = map (module: fails (withModules [ module ])) [
      # Not made with `mkCheck`.
      { localCrates.checks.help = { enable = true; check = "true"; }; }
      # The options of a check are known.
      ({ mkCheck, ... }: { localCrates.checks.help = { enabled = true; check = mkCheck { script = _: "true"; }; }; })
      # Built-in checks have no `check`.
      ({ mkCheck, ... }: { localCrates.checks.tests.check = mkCheck { script = _: "true"; }; })
      ({ mkCheck, ... }: { localCrates.checks.clippyTests.check = mkCheck { script = _: "true"; }; })
      ({ mkCheck, ... }: { localCrates.checks."a check".check = mkCheck { script = _: "true"; }; })
      # Different checks of the same name conflict, unless a priority decides.
      ({ mkCheck, ... }: {
        localCrates.checks.help.check = mkCheck { script = _: "true"; };
        crates.root.checks.help.check = mkCheck { script = _: "false"; };
      })
      # Only workspace members have checks.
      ({ mkCheck, ... }: { crates.dep.checks.help = { enable = true; check = mkCheck { script = _: "true"; }; }; })
      # The script must be a function.
      ({ mkCheck, ... }: { localCrates.checks.help.check = mkCheck { script = "true"; }; })
      ({ mkCheck, ... }: {
        localCrates.checks.help = { enable = true; check = lib.mkDefault (mkCheck { script = _: "true"; }); };
        crates.root.checks.help.check = mkCheck { script = _: "false"; };
      })
    ];
    expected = [ true true true true true true true true false ];
  };

  # The derivation of a check: its script gets the context, what the script
  # doesn't use isn't evaluated (these mock crates can't be built), and
  # `inputs` and `env` may be functions of the context.
  testCustomCheckDerivation =
    let
      checksWith = module: (crate2nixWith {
        # No checks of a mock builder's arguments here, only their names.
        buildRustCrateForPkgs = _: lib.makeOverridable (args: pkgs.runCommand "rust_${args.crateName}-${args.version}"
          { passthru = { inherit (args) crateName version; crateFeatures = [ ]; src = ./.; }; } "touch $out");
        crate2nixConfigModules = [ module ];
      }).memberChecks "pkg_root";
      checks = checksWith ({ mkCheck, ... }: {
        localCrates.checks.help = {
          enable = true;
          check = mkCheck {
            inputs = { pkgs, ... }: [ pkgs.hello ];
            env = { testRun, ... }: testRun."*".env // { CHECKED = true; };
            script = { crate, ... }: "echo ${crate.crateName} ${crate.version} ${crate.relativePath}";
          };
        };
        localCrates.test.run."*".env.RUST_LOG = "debug";
        localCrates.checks.off.check = mkCheck { script = _: "true"; };
      });
      withoutCheck = checksWith ({ mkCheck, ... }: {
        crates.pm.checks.help.check = mkCheck { script = _: "true"; };
        crates.root.checks.help.enable = true;
      });
    in
    {
      expr = {
        names = builtins.attrNames checks;
        inherit (checks.help) name;
        inputs = map lib.getName checks.help.nativeBuildInputs;
        env = { inherit (checks.help) CHECKED RUST_LOG; };
        script = lib.hasInfix "\necho root 1.0.0 /root\n" checks.help.checkPhase;
        withoutCheckFails = !(builtins.tryEval withoutCheck.help.drvPath).success;
      };
      expected = {
        names = [ "help" ];
        name = "rust_root-1.0.0-help";
        inputs = [ "hello" ];
        env = { CHECKED = "1"; RUST_LOG = "debug"; };
        script = true;
        withoutCheckFails = true;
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
      pm = {
        normal = "allow";
        buildPlatform = "warn";
        tests = "allow";
        buildPlatformTests = "warn";
        examples = "allow";
        buildPlatformExamples = "warn";
        benches = "allow";
        buildPlatformBenches = "warn";
      };
      dep = { capLints = "allow"; };
    };
  };

  # Environment variables merge by name.
  # Environment variables are attributes of the derivation, like crate
  # overrides set them.
  testEnv = {
    expr = lib.mapAttrs (_: c: { inherit (c) A B; }) (withModules [{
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

  # `targetPlatform` applies to all other crates, after the settings for both
  # roles, and never to those that run during the build.
  testTargetPlatform = {
    expr = attrOf "extraRustcOpts" (withModules [{
      allCrates.extraRustcOpts = [ "all" ];
      allCrates.targetPlatform.extraRustcOpts = [ "all.target" ];
      crates.dep.targetPlatform.extraRustcOpts = [ "dep.target" ];
      crates.pm.targetPlatform.extraRustcOpts = [ "pm.target" ];
    }]);
    expected = {
      root = [ "all" "all.target" ];
      dep = [ "all" "all.target" "dep.target" ];
      dep2 = [ "all" "all.target" "dep.target" ];
      pm = [ "all" ];
      build_dep = [ "all" ];
    };
  };

  # A crate gets one of the two blocks, so they don't conflict with each
  # other, only with the settings for both roles.
  testTargetPlatformConflicts = {
    expr = map (module: fails (withModules [ module ])) [
      { allCrates.buildPlatform.capLints = "allow"; allCrates.targetPlatform.capLints = "warn"; }
      { allCrates.capLints = "allow"; allCrates.targetPlatform.capLints = "warn"; }
      { allCrates.capLints = lib.mkDefault "allow"; allCrates.targetPlatform.capLints = "warn"; }
    ];
    expected = [ false true false ];
  };

  # `test.build` comes after `targetPlatform` in the test graph.
  testTargetPlatformTestBuild = {
    expr = (builtWith {
      crate2nixConfigModules = [{
        localCrates.test.build.extraRustcOpts = [ "test" ];
        localCrates.targetPlatform.extraRustcOpts = [ "target" ];
      }];
      runTests = true;
    }).root.extraRustcOpts;
    expected = [ "target" "test" ];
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

  testWorkspaceMember = {
    expr =
      let
        built = builtWith {
          crates = crates // {
            pkg_root = crates.pkg_root // { localCrate.relativePath = ""; };
            pkg_pm = local "pm" { procMacro = true; localCrate.relativePath = "/nested/macros"; };
          };
          crate2nixConfigModules = [{
            localCrates.src = /fake/workspace;
            localCrates.workspaceMember = true;
            crates.dep.targetPlatform.workspaceMember = "-other/dep";
          }];
        };
      in
      attrOf "workspace_member" built;
    expected = {
      root = ".";
      pm = "nested/macros";
      dep = "./-other/dep";
      dep2 = "./-other/dep";
      build_dep = null;
    };
  };

  testInvalidWorkspaceMember = {
    expr = map
      (workspaceMember: fails (withModules [{
        crates.dep.workspaceMember = workspaceMember;
      }]).dep.workspace_member) [ true "" "/absolute" "../outside" "nested/../outside" "$var" ];
    expected = [ true true true true true true ];
  };

  # A git crate whose `src` crate2nixConfig replaces without setting
  # `workspace_member` gets `workspace_member = null`, so that
  # buildRustCrate searches the new `src`; an explicit one wins.
  testGitCrateNewSrcSearches = {
    expr =
      let
        gitCrates = crates // {
          "pkg_dep" = crate "dep" { version = "1.2.3"; workspace_member = "sub"; };
        };
        depWith = module: (builtWith {
          crates = gitCrates;
          crate2nixConfigModules = [ module ];
        }).dep;
        pick = d: { inherit (d) src workspace_member; };
      in
      {
        layer = pick (depWith { crates.dep = { src = /fake/new; workspaceMember = "other"; }; });
        src = pick (depWith { crates.dep.src = /fake/new; });
        override = pick (depWith { crates.dep.overrideBuildRustCrateArgs = attrs: { src = "${attrs.src}/sub"; }; });
        explicit = pick (depWith {
          crates.dep.overrideBuildRustCrateArgs = attrs: { src = "${attrs.src}/sub"; workspace_member = "."; };
        });
        unchanged = pick (depWith { crates.dep.preBuild = "echo"; });
      };
    expected = {
      layer = { src = /fake/new; workspace_member = "other"; };
      src = { src = /fake/new; workspace_member = null; };
      override = { src = "/fake/src/dep/sub"; workspace_member = null; };
      explicit = { src = "/fake/src/dep/sub"; workspace_member = "."; };
      unchanged = { src = "/fake/src/dep"; workspace_member = "sub"; };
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
      { crates.root.targetPlatform.release = false; }
      { allCrates.targetPlatform.noSuchOption = true; }
      { allCrates.targetPlatform.extraRustcOpts = [ "-C" "opt-level=3" ]; }
      { localCrates.test.build.codegenUnits = 1; }
      { allCrates.extraRustcOpts = [ "-C" "opt-level=3" ]; }
      { crates.dep.extraRustcOpts = [ "-Ccodegen-units=1" ]; }
      { allCrates.dropDependencies = true; }
      { crates.dep.noSuchOption = true; }
      { allCrates.extraRustcOpts = [ "-C" "debuginfo=1" ]; }
    ];
    expected = [ true true true true true true true true true true true false ];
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

  # The same with `targetPlatform`: the proc-macro doesn't get its settings.
  testBuiltRustCratesForRootsTargetPlatform = {
    expr =
      let
        root = ((crate2nixWith {
          crate2nixConfigModules = [{ allCrates.targetPlatform.extraRustcOpts = [ "target" ]; }];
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
    expected = { root = [ "target" ]; pm = [ ]; };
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



  # Variables can be paths, and replace attributes that crate2nix sets.
  testEnvValues = {
    expr =
      let
        root = (withModules [{
          crates.root.env = { SOME_PATH = /fake/path; CARGO_CRATE_NAME = "other"; };
        }]).root;
      in
      { inherit (root) SOME_PATH CARGO_CRATE_NAME; };
    expected = { SOME_PATH = /fake/path; CARGO_CRATE_NAME = "other"; };
  };

  # Arguments of buildRustCrate aren't environment variables.
  testEnvArguments = {
    expr = map (module: fails (withModules [ module ])) [
      { allCrates.env.src = "x"; }
      { crates.dep.buildPlatform.env.crateName = "x"; }
      { allCrates.env.SRC = "x"; }
    ];
    expected = [ true true false ];
  };

  # Nor names of attributes of the derivation.
  testEnvDerivationAttributes = {
    expr = map (module: fails (withModules [ module ])) [
      { allCrates.env.name = "x"; }
      { crates.dep.env.outputs = [ "out" ]; }
      { allCrates.env.NAME = "x"; }
    ];
    expected = [ true true false ];
  };

  # `src = null` keeps the crate's source.
  testSrcNull = {
    expr = (attrOf "src" (withModules [
      { allCrates.src = /fake/other; }
      { crates.dep.src = lib.mkForce null; }
    ])).dep;
    expected = "/fake/src/dep";
  };

  # Keys of `crates` can depend on `pkgs`: when cross-compiling, the
  # crates built for the build platform get those of its package set.
  testCrossKeysDependOnPkgs =
    let
      evaluate = isBuild: configLib.evaluate {
        modules = [
          ({ pkgs, ... }: {
            crates = if pkgs.isBuild then { build_dep.capLints = "warn"; } else { dep.capLints = "deny"; };
          })
        ];
        pkgs = { inherit isBuild; };
      };
      resolved = configLib.resolve {
        evaluations = { target = evaluate false; build = evaluate true; };
        inherit crates;
        isCross = true;
      };
      apply = packageId: usesBuildPackages: (resolved.apply
        {
          inherit packageId usesBuildPackages;
          forBuildPlatform = usesBuildPackages;
          forTests = false;
        }
        { }).capLints or null;
    in
    {
      expr = [ (apply "pkg_dep" false) (apply "pkg_dep" true) (apply "pkg_build_dep" true) (apply "pkg_build_dep" false) ];
      expected = [ "deny" null "warn" null ];
    };

  # The same for layers that are modules with arguments.
  testCrossLayerFunctions =
    let
      evaluate = platform: configLib.evaluate {
        modules = [{
          allCrates = { pkgs, ... }: { capLints = pkgs.capLints; };
          crates.build_dep = { pkgs, ... }: { extraRustcOpts = [ pkgs.capLints ]; };
        }];
        pkgs = { capLints = platform; };
      };
      resolved = configLib.resolve {
        evaluations = { target = evaluate "deny"; build = evaluate "warn"; };
        inherit crates;
        isCross = true;
      };
      apply = packageId: usesBuildPackages:
        let
          applied = resolved.apply
            {
              inherit packageId usesBuildPackages;
              forBuildPlatform = usesBuildPackages;
              forTests = false;
            }
            { };
        in
        [ applied.capLints (applied.extraRustcOpts or [ ]) ];
    in
    {
      expr = [ (apply "pkg_dep" false) (apply "pkg_dep" true) (apply "pkg_build_dep" true) ];
      expected = [ [ "deny" [ ] ] [ "warn" [ ] ] [ "warn" [ "warn" ] ] ];
    };

  # CPU-specific flags that reach the crates built for the build platform
  # warn when cross-compiling, those in `targetPlatform` don't reach them.
  testCrossTargetSpecificFlagsWarning =
    let
      warnsWith = crates: module:
        let
          evaluated = configLib.evaluate { modules = [ module ]; inherit pkgs; };
        in
        (configLib.resolve {
          evaluations = { target = evaluated; build = evaluated; };
          inherit crates;
          isCross = true;
        }).warnings != [ ];
      flags = [ "-C" "target-cpu=native" ];
      # The dev-dependencies of a local crate run during the build only if it
      # is a proc-macro.
      withDevDependency = procMacro: {
        local = {
          crateName = "local";
          version = "0.1.0";
          localCrate = { };
          inherit procMacro;
          devDependencies = [{ name = "testing"; packageId = "testing"; }];
        };
        testing = { crateName = "testing"; version = "0.1.0"; };
      };
      testingFlags = { crates.testing.extraRustcOpts = flags; };
    in
    {
      expr = map (warnsWith crates) [
        { allCrates.extraRustcOpts = flags; }
        { allCrates.buildPlatform.extraRustcOpts = flags; }
        { allCrates.targetPlatform.extraRustcOpts = flags; }
      ] ++ map (procMacro: warnsWith (withDevDependency procMacro) testingFlags) [ true false ];
      expected = [ true true false true false ];
    };

  # Error messages: all problems of a layer, the `@` hint only for
  # `<name>:<version>` (package ids with URLs aren't keys).
  testErrorMessages =
    let
      errorsOf = modules: (configLib.resolve {
        evaluations = rec {
          target = configLib.evaluate { inherit modules pkgs; };
          build = target;
        };
        inherit crates;
        isCross = false;
      }).errors;
    in
    {
      expr = {
        together = errorsOf [{ allCrates = { foo = 1; extraRustcOpts = [ "-C" "opt-level=3" ]; }; }];
        colon = errorsOf [{ crates."dep:1.2.3" = { }; }];
        # Not a valid key, without a hint about `@`.
        url = fails (errorsOf [{ crates."registry+https://github.com/rust-lang/crates.io-index#dep@1.2.3" = { }; }]);
      };
      expected = {
        together = [
          "`allCrates.foo` (in `<unknown-file>`) is not an option. Did you mean `allCrates.doc`, `allCrates.env`, `allCrates.src`?"
          "`allCrates.extraRustcOpts` sets `opt-level`: use cargo profiles instead, e.g. `cargoProfiles.release.package.<name>.opt-level`, see https://nix-community.github.io/crate2nix/32_configuring/60_profiles/"
        ];
        colon = [ "`crates.\"dep:1.2.3\"`: use `@` between name and version, e.g. `crates.\"dep@1.2.3\"`." ];
        url = true;
      };
    };

  # Unknown names under the same block from several modules are reported
  # as unknown, not as a conflict.
  testUnknownNamesFromSeveralModules = {
    expr = fails (withModules [
      { allCrates.test.buildx = 1; }
      { allCrates.test.foo = 2; }
    ]);
    expected = true;
  };

  # Crates with the same name and version (e.g. from crates.io and git)
  # get the package id in their name.
  testDuplicateNamesAndVersions = {
    expr = builtins.attrNames (pkgs.callPackage ./cargoNixInternal.nix {
      crates = {
        "a 1.0.0 (registry)" = crate "a" { };
        "a 1.0.0 (git)" = crate "a" { };
        "b 1.0.0" = crate "b" { };
      };
      crate2nixConfigModules = [{ allCrates.capLints = "warn"; }];
    }).crate2nixConfigResolved.byCrate;
    expected = [ "a@1.0.0 (a 1.0.0 (git))" "a@1.0.0 (a 1.0.0 (registry))" "b@1.0.0" ];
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
                testCargoProfile = null;
                dotCargoConfig = null;
              };
              inherit passed;
            })
          ];
        }).config;
        select = c: {
          inherit (c) featureUnification applyCargoProfiles cargoProfileDefaults testCargoProfile dotCargoConfig;
          # The layers are unmerged modules: evaluate `localCrates` on its own.
          capLints = (configLib.evaluateLayer pkgs c.localCrates).config.capLints;
        };
      in
      map select [
        (configWith { modules = [ ]; })
        (configWith { modules = [{ baseConfig = "0.16"; }]; })
        (configWith {
          modules = [
            ({ lib, ... }: {
              baseConfig = "0.16";
              featureUnification = lib.mkDefault "package";
              testCargoProfile = lib.mkDefault null;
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
      {
        featureUnification = "package";
        applyCargoProfiles = null;
        cargoProfileDefaults = false;
        testCargoProfile = null;
        dotCargoConfig = null;
        capLints = null;
      }
      {
        featureUnification = "workspace";
        applyCargoProfiles = true;
        cargoProfileDefaults = true;
        testCargoProfile = "test";
        dotCargoConfig = true;
        capLints = "warn";
      }
      {
        featureUnification = "package";
        applyCargoProfiles = true;
        cargoProfileDefaults = true;
        testCargoProfile = null;
        dotCargoConfig = true;
        capLints = "deny";
      }
      # An explicitly passed argument (here `dotCargoConfig = null`) beats
      # the base config.
      {
        featureUnification = "workspace";
        applyCargoProfiles = true;
        cargoProfileDefaults = true;
        testCargoProfile = "test";
        dotCargoConfig = null;
        capLints = "warn";
      }
    ];
  };

  # The crate settings of a base config reach the crates.
  testBaseConfigAppliesToCrates = {
    expr = attrOf "capLints" (withModules [{ baseConfig = "0.16"; }]);
    expected = { root = "warn"; pm = "warn"; dep = null; dep2 = null; build_dep = null; };
  };

  # The undocumented alias of "0.16", also together with "0.16" itself.
  testBaseConfigAlias = {
    expr =
      let
        evaluated = configLib.evaluate {
          inherit pkgs;
          modules = [{ baseConfig = "0.16-workspace"; } { baseConfig = "0.16"; }];
        };
      in
      {
        inherit (evaluated.config) baseConfig featureUnification;
        inDescription = lib.hasInfix "0.16-workspace" evaluated.options.baseConfig.type.description;
      };
    expected = { baseConfig = "0.16"; featureUnification = "workspace"; inDescription = false; };
  };

  testUnknownBaseConfig = {
    expr = fails (configLib.evaluate { inherit pkgs; modules = [{ baseConfig = "0.99"; }]; }).config.baseConfig;
    expected = true;
  };

  # In JSON mode, base configs leave out what it can't apply: profiles,
  # feature unification and checks.
  testBaseConfigsInJsonMode = {
    expr =
      let
        evaluated = baseConfig: format: configLib.evaluate {
          inherit pkgs;
          modules = [{ inherit baseConfig format; }];
        };
        summary = e:
          let localCrates = (configLib.evaluateLayer pkgs e.config.localCrates).config; in {
            profiles = e.options.applyCargoProfiles.isDefined;
            testCargoProfile = e.options.testCargoProfile.isDefined;
            featureUnification = e.options.featureUnification.isDefined;
            dotCargoConfig = e.config.dotCargoConfig;
            inherit (localCrates) capLints;
            testsCheck = localCrates.checks.tests.enable;
          };
      in
      map (args: summary (evaluated args.baseConfig args.format)) [
        { baseConfig = "0.16"; format = "nix"; }
        { baseConfig = "0.16"; format = "json"; }
      ];
    expected = [
      { profiles = true; testCargoProfile = true; featureUnification = true; dotCargoConfig = true; capLints = "warn"; testsCheck = true; }
      { profiles = false; testCargoProfile = false; featureUnification = false; dotCargoConfig = true; capLints = "warn"; testsCheck = null; }
    ];
  };

  # The `clippy` and `clippyTests` checks: with a buildRustCrate that
  # supports `checkOnly`, without code generation and without the hooks
  # after compilation, which might use the missing libraries and
  # executables; the hooks before compilation stay. `clippyTests` then
  # doesn't record the test executables (`crateTestBuild`'s postInstall).
  # With one that only supports `clippy`, as before: `clippyTests` as the
  # test build of `tests`.
  testClippyCheckOnly =
    let
      mockBuilder = features: lib.makeOverridable (args: pkgs.runCommand "rust_${args.crateName}-${args.version}"
        {
          checkOnly = args.checkOnly or false;
          buildTests = args.buildTests or false;
          # For `crateTestBuild`.
          inherit (args) crateName;
          metadata = "0123456789";
          preBuild = args.preBuild or "";
          postBuild = args.postBuild or "";
          postInstall = args.postInstall or "";
          passthru.crate2nix = { builder = "crate2nix"; inherit features; };
        } "touch $out");
      checksWith = features: (crate2nixWith {
        buildRustCrateForPkgs = _: mockBuilder features;
        crate2nixConfigModules = [{
          localCrates.checks.clippy = { enable = true; tests = true; };
          crates.root.preBuild = "echo before";
          crates.root.postBuild = "cp target/bin/root $out/";
          crates.root.postInstall = "test -x $out/bin/root";
        }];
      }).memberChecks "pkg_root";
      summary = drv: {
        inherit (drv.drvAttrs) name checkOnly buildTests preBuild postBuild;
        postInstall = lib.head (lib.splitString "\n" drv.drvAttrs.postInstall);
        recordsTests = lib.hasInfix "tests.json" drv.drvAttrs.postInstall;
      };
      checkOnly = checksWith [ "clippy" "checkOnly" ];
      fallback = checksWith [ "clippy" ];
    in
    {
      expr = {
        checkOnly = summary checkOnly.clippy;
        checkOnlyTests = summary checkOnly.clippyTests;
        fallback = summary fallback.clippy;
        fallbackTests = summary fallback.clippyTests;
      };
      expected = {
        checkOnly = {
          name = "rust_root-1.0.0-clippy";
          checkOnly = true;
          buildTests = false;
          preBuild = "echo before";
          postBuild = "";
          postInstall = "";
          recordsTests = false;
        };
        checkOnlyTests = {
          name = "rust_root-1.0.0-clippy";
          checkOnly = true;
          buildTests = true;
          preBuild = "echo before";
          postBuild = "";
          postInstall = "";
          recordsTests = false;
        };
        fallback = {
          name = "rust_root-1.0.0-clippy";
          checkOnly = false;
          buildTests = false;
          preBuild = "echo before";
          postBuild = "cp target/bin/root $out/";
          postInstall = "test -x $out/bin/root";
          recordsTests = false;
        };
        fallbackTests = {
          name = "rust_root-1.0.0-clippy";
          checkOnly = false;
          buildTests = true;
          preBuild = "echo before";
          postBuild = "cp target/bin/root $out/";
          postInstall = "test -x $out/bin/root";
          recordsTests = true;
        };
      };
    };

  # Cargo.nix.tera checks this version for a library shipped with crate2nix:
  # change both together.
  testInterfaceVersion = {
    expr = configLib.interfaceVersion;
    expected = 1;
  };

  # Every option that isn't an argument of Cargo.nix (those get their
  # value from `argumentsModule`) has a default. Newer releases of nixpkgs'
  # `lib` give a `types.nullOr` option without `default` the value null;
  # older ones (e.g. 25.11pre) fail when it is read ("was accessed but has
  # no value defined"), e.g. `toolchain.package` with only `toolchain.file`.
  testOptionsHaveDefaults = {
    expr =
      let
        inherit (configLib.evaluate { modules = [ ]; inherit pkgs; }) options;
        all = lib.collect lib.isOption (builtins.removeAttrs options [ "_module" ]);
      in
      map (o: lib.showOption o.loc)
        (builtins.filter (o: !(o ? default) && !(configLib.argumentOptions ? ${lib.head o.loc})) all);
    expected = [ ];
  };
}
