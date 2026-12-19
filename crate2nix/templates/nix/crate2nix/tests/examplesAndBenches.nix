{ lib, pkgs, crate2nix }:
let
  # A workspace member with examples, benchmarks, a dependency and a
  # dev-dependency.
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  member = crate "member" {
    localCrate = { relativePath = "/member"; src = /fake/src; };
    dependencies = [{ name = "dep"; packageId = "dep"; }];
    devDependencies = [{ name = "dev_dep"; packageId = "dev_dep"; }];
    features = { extra = [ ]; };
    examples = [
      { name = "simple"; path = "examples/simple.rs"; requiredFeatures = [ ]; }
      { name = "plugin"; path = "examples/plugin.rs"; crateType = [ "cdylib" ]; requiredFeatures = [ ]; }
    ];
    benches = [
      { name = "harnessed"; path = "benches/harnessed.rs"; requiredFeatures = [ ]; }
      { name = "plain"; path = "benches/plain.rs"; harness = false; requiredFeatures = [ ]; }
    ];
  };
  crates = {
    inherit member;
    "dep" = crate "dep" { };
    "dev_dep" = crate "dev_dep" { };
  };

  # A stand-in for crate2nix's buildRustCrate, see clippyChecks.nix.
  fakeCrateWith = features: args: {
    inherit args;
    name = args.name or "rust_${args.crateName}-${args.version}";
    crate2nix = { builder = "crate2nix"; inherit features; };
    override = f: fakeCrateWith features (args // f args);
    overrideAttrs = f: fakeCrateWith features (args // f (args // { name = (fakeCrateWith features args).name; }));
  };
  fakeCrate = fakeCrateWith [ "examplesBenches" ];

  crate2nixWith = args: pkgs.callPackage ./cargoNixInternal.nix ({
    inherit crates;
    buildRustCrateForPkgs = _: fakeCrate;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "member" ];
  } // args);
  with_ = args: modules: crate2nixWith (args // { crate2nixConfigModules = modules; });
  examplesWith = args: modules: (with_ args modules).memberExamplesBuild "member";
  benchesWith = args: modules: (with_ args modules).memberBenchesBuild "member";

  summary = crate: {
    buildTargets = crate.args.buildTargets;
    targets = map (t: t.name) (crate.args.crateExamples or crate.args.crateBenches);
    buildTests = crate.args.buildTests or false;
    recorded = crate.args ? examples || crate.args ? benches;
    dependencies = map (d: d.args.crateName) crate.args.dependencies;
  };
  # Whether building the crate `drv` (as far as `summary` looks) fails.
  # An unsupported buildRustCrate gives a value whose use fails.
  fails = drv:
    let
      type = builtins.tryEval (drv.type or null);
    in
    !type.success
    || type.value == "crate2nix-unsupported" && !(builtins.tryEval drv.drvPath).success
    || type.value != "crate2nix-unsupported" && !(builtins.tryEval (builtins.deepSeq (summary drv) true)).success;
in
{
  # `examplesBuild` and `benchesBuild` build the member with its
  # dev-dependencies, but not its tests, and pass its examples or
  # benchmarks to buildRustCrate, not Cargo.nix's lists.
  testTargetsBuildArguments = {
    expr = {
      examples = summary (examplesWith { } [ ]);
      benches = summary (benchesWith { } [ ]);
      crateExamples = (examplesWith { } [ ]).args.crateExamples;
    };
    expected = {
      examples = {
        buildTargets = [ "examples" ];
        targets = [ "simple" "plugin" ];
        buildTests = false;
        recorded = false;
        dependencies = [ "dep" "dev_dep" ];
      };
      benches = {
        buildTargets = [ "benches" ];
        targets = [ "harnessed" "plain" ];
        buildTests = false;
        recorded = false;
        dependencies = [ "dep" "dev_dep" ];
      };
      crateExamples = member.examples;
    };
  };

  # `example.targets.<name>.enable = false` and `bench.targets` leave a
  # target out; a name that the crate doesn't have is an error, also in
  # `bench.run`.
  testTargetsEnable = {
    expr = {
      examples = (summary (examplesWith { } [{ crates.member.example.targets.plugin.enable = false; }])).targets;
      benches = (summary (benchesWith { } [{ localCrates.bench.targets.harnessed.enable = false; }])).targets;
      unknownExample = fails (examplesWith { } [{ crates.member.example.targets.nope.enable = false; }]);
      unknownBench = fails (benchesWith { } [{ crates.member.bench.run.nope.flags = [ "x" ]; }]);
      # `bench.run."*"` isn't a name.
      allBenches = fails (benchesWith { } [{ crates.member.bench.run."*".flags = [ "x" ]; }]);
    };
    expected = {
      examples = [ "simple" ];
      benches = [ "plain" ];
      unknownExample = true;
      unknownBench = true;
      allBenches = false;
    };
  };

  # `example.build` and `bench.build` reach their builds, `test.build`
  # doesn't, and they don't reach the test build or `build`.
  testTargetsBuildSettings =
    let
      modules = [{
        localCrates.test.build.env.FROM = "test";
        localCrates.example.build.env.FROM = "example";
        localCrates.bench.build.env.FROM = "bench";
      }];
      internal = with_ { } modules;
    in
    {
      expr = {
        examples = (internal.memberExamplesBuild "member").args.FROM or null;
        benches = (internal.memberBenchesBuild "member").args.FROM or null;
        tests = (internal.buildRustCrateWithFeatures { packageId = "member"; buildTests = true; }).args.FROM or null;
      };
      expected = {
        examples = "example";
        benches = "bench";
        tests = "test";
      };
    };

  # The examples are built with the profile of `build`, the benchmarks with
  # `benchCargoProfile` ("bench" by default, which inherits from
  # "release"), or with that of `build` if it is null.
  testTargetsProfiles =
    let
      profiles = {
        dev = { };
        release = { };
        test.inherits = "dev";
        bench = { inherits = "release"; opt-level = 2; };
      };
      optLevel = crate: lib.findFirst (lib.hasPrefix "-C opt-level=") null (crate.args.extraRustcOpts or [ ]);
      for = args:
        let
          withProfiles = args // { profilesFromCargoToml = profiles; };
        in
        {
          examples = optLevel (examplesWith withProfiles [ ]);
          benches = optLevel (benchesWith withProfiles [ ]);
        };
      applied = { applyCargoProfiles = true; cargoProfileDefaults = true; };
    in
    {
      expr = {
        default = for applied;
        debug = for (applied // { release = false; });
        noBenchProfile = for (applied // { benchCargoProfile = null; release = false; });
        # Like `testCargoProfile`, `benchCargoProfile` applies the profiles
        # also if they don't apply to `build`.
        notApplied = for { };
      };
      expected = {
        default = { examples = "-C opt-level=3"; benches = "-C opt-level=2"; };
        debug = { examples = "-C opt-level=0"; benches = "-C opt-level=2"; };
        noBenchProfile = { examples = "-C opt-level=0"; benches = "-C opt-level=0"; };
        notApplied = { examples = null; benches = "-C opt-level=2"; };
      };
    };

  # Without crate2nix's buildRustCrate (or one of an older crate2nix), the
  # builds are errors that explain how to switch.
  testTargetsNeedCrate2nixBuilder = {
    expr = {
      upstream = fails (examplesWith { buildRustCrateForPkgs = _: args: { inherit args; name = "x"; }; } [ ]);
      older = fails (benchesWith { buildRustCrateForPkgs = _: fakeCrateWith [ "clippy" ]; } [ ]);
      # Not derivations, so that the other attributes of a member work.
      notDerivation = (benchesWith { buildRustCrateForPkgs = _: fakeCrateWith [ "clippy" ]; } [ ]).type;
      drvPathFails = !(builtins.tryEval (benchesWith { buildRustCrateForPkgs = _: fakeCrateWith [ "clippy" ]; } [ ]).drvPath).success;
    };
    expected = {
      upstream = true;
      older = true;
      notDerivation = "crate2nix-unsupported";
      drvPathFails = true;
    };
  };

  # A Cargo.nix of an older crate2nix doesn't record the examples and
  # benchmarks: none are built (with a warning).
  testTargetsNotRecorded = {
    expr = (summary ((crate2nixWith {
      crates = crates // { member = removeAttrs member [ "examples" "benches" ]; };
    }).memberExamplesBuild "member")).targets;
    expected = [ ];
  };

  # The checks `examples` and `benches` are opt-in and not in `tests`.
  testTargetsChecks = {
    expr = {
      none = builtins.attrNames ((with_ { } [{ localCrates.checks.tests.enable = true; }]).memberChecks "member");
      both = builtins.attrNames ((with_ { } [{
        localCrates.checks.examples.enable = true;
        localCrates.checks.benches.enable = true;
      }]).memberChecks "member");
      examplesIsBuild =
        let
          internal = with_ { } [{ localCrates.checks.examples.enable = true; }];
        in
        summary (internal.memberChecks "member").examples == summary (internal.memberExamplesBuild "member");
    };
    expected = {
      none = [ "tests" ];
      both = [ "benches" "examples" ];
      examplesIsBuild = true;
    };
  };

  # The examples and benchmarks are built with the features of the test
  # build, with featureUnification = "package" and "workspace".
  testTargetsFeatures =
    let
      for = args:
        let
          internal = with_ args [ ];
          testGraph = internal.builtRustCratesWithFeatures {
            packageId = "member";
            features = [ "default" "extra" ];
            runTests = true;
          };
        in
        (internal.memberExamplesBuild "member").args.features == testGraph.crates.member.args.features;
    in
    {
      expr = {
        package = for { rootFeatures = [ "default" "extra" ]; };
        workspace = for { rootFeatures = [ "default" "extra" ]; featureUnification = "workspace"; };
      };
      expected = {
        package = true;
        workspace = true;
      };
    };
}
