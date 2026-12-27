# The warning of JSON mode (lib/build-from-json.nix) about the crate2nixConfig
# options that it ignores.
{ lib, pkgs, crate2nix }:
let
  configLib = import ../config.nix { inherit lib; };
  jsonWith = args: import ../../../../../lib/build-from-json.nix ({
    inherit pkgs lib;
    src = ../../../../../sample_projects/nested_crates;
    resolvedJson = ../../../../../sample_projects/nested_crates/Cargo.json;
    # The arguments of buildRustCrate instead of derivations.
    buildRustCrateForPkgs = _: lib.id;
  } // args);
  warningsOf = crate2nixConfig: (jsonWith { inherit crate2nixConfig; }).crate2nixConfigIgnoredWarnings;
  warning = options: [
    "crate2nix: JSON mode ignores these crate2nixConfig options: ${options}. Checks and test runs need a generated Cargo.nix."
  ];
  # Whether `use` of the JSON mode's result prints warnings.
  warnsWhen = use: crate2nixConfig:
    let
      cargoNix = jsonWith {
        inherit crate2nixConfig;
        lib = lib // { warn = message: _: throw message; };
      };
    in
      !(builtins.tryEval (builtins.seq (use cargoNix) true)).success;
  building = cargoNix: cargoNix.workspaceMembers.nested_crates.build.crateName;
in
{
  # All layers, and only the settings that a module sets.
  testWarnsForChecks = {
    expr = warningsOf {
      allCrates.checks.doctests.enable = true;
      localCrates.checks.clippy = { enable = true; tests = true; };
      localCrates.checks.fmt.enable = true;
      localCrates.checks.testTargets.enable = true;
      dependencyCrates.checks.tests.enable = true;
      crates.nested_crates.checks.tests.enable = lib.mkDefault true;
      crates."inner@0.1".checks.clippy.args = [ "-Dwarnings" "-Wclippy::pedantic" ];
    };
    expected = warning (lib.concatStringsSep ", " [
      "allCrates.checks.doctests"
      "localCrates.checks.clippy"
      "localCrates.checks.fmt"
      "localCrates.checks.testTargets"
      "dependencyCrates.checks.tests"
      "crates.\"inner@0.1\".checks.clippy"
      "crates.\"nested_crates\".checks.tests"
    ]);
  };

  testWarnsForTestRun = {
    expr = map warningsOf [
      { allCrates.test.run."*".flags = [ "--skip" "slow" ]; }
      { localCrates.test.run.integration."*".inputs = [ pkgs.hello ]; }
      { dependencyCrates.test.run.doc."*".preRun = "true"; }
      { crates.nested_crates.test.run.lib.nested_crates.env.A = "1"; }
      { crates.nested_crates.test.run.integration.it.runner = { runScript, ... }: runScript; }
    ];
    expected = map warning [
      "allCrates.test.run"
      "localCrates.test.run"
      "dependencyCrates.test.run"
      "crates.\"nested_crates\".test.run"
      "crates.\"nested_crates\".test.run"
    ];
  };

  testWarnsForNextest = {
    expr = map warningsOf [
      { localCrates.test.engine = "nextest"; }
      { crates.nested_crates.test.nextest.profile = "ci"; }
      { localCrates.test.groups.a.filter = "all()"; }
      { localCrates.test.engine = "libtest"; localCrates.test.nextest.profile = "default"; }
    ];
    expected = map warning [
      "localCrates.test.engine"
      "crates.\"nested_crates\".test.nextest"
      "localCrates.test.groups"
    ] ++ [ [ ] ];
  };

  # The checks `examples` and `benches` and `bench.run`, which only the
  # `benches` check uses, are ignored; `benchCargoProfile` too. The builds
  # of the examples and benchmarks (`example.build`, `bench.targets`, ...)
  # aren't, JSON mode has `examplesBuild` and `benchesBuild`.
  testWarnsForExamplesAndBenches = {
    expr = map warningsOf [
      { localCrates.checks.examples.enable = true; }
      { crates.nested_crates.checks.benches.enable = true; }
      { allCrates.bench.run."*".flags = [ "a" ]; }
      { crates.nested_crates.bench.run.some.env.A = "1"; }
      { localCrates.example.build.capLints = "warn"; localCrates.bench.targets.some.enable = false; }
    ];
    expected = map warning [
      "localCrates.checks.examples"
      "crates.\"nested_crates\".checks.benches"
      "allCrates.bench.run"
      "crates.\"nested_crates\".bench.run"
    ] ++ [ [ ] ];
  };

  testWarnsForRustProject = {
    expr = map warningsOf [
      { rustProject.check = null; }
      { rustProject.sysrootSrc = "/library"; }
      { }
    ];
    expected = map
      (option: [
        "crate2nix: JSON mode ignores these crate2nixConfig options: ${option}. `rustProjectJson` needs a generated Cargo.nix."
      ]) [ "rustProject.check" "rustProject.sysrootSrc" ] ++ [ [ ] ];
  };

  # One warning for everything that is ignored.
  testOneWarning = {
    expr = warningsOf {
      rootFeatures = [ "a" ];
      localCrates.checks.tests.enable = true;
      localCrates.test.run."*".postRun = "true";
    };
    expected = [
      ("crate2nix: JSON mode ignores these crate2nixConfig options: rootFeatures, localCrates.checks.tests, localCrates.test.run."
        + " Pass the features to `crate2nix generate --format json`."
        + " Checks and test runs need a generated Cargo.nix.")
    ];
  };

  # Cargo resolved the features: the docs have those of `build`. The other
  # `doc` options apply.
  testWarnsForDocFeatures = {
    expr = map warningsOf [
      { crates.nested_crates.doc.features = "all"; }
      { localCrates.doc.features = [ "default" ]; localCrates.checks.docs.enable = true; }
      { allCrates.doc = { rustdocFlags = [ "-x" ]; includeInDependents = false; features = "build"; }; }
    ];
    expected = [
      [ "crate2nix: JSON mode ignores these crate2nixConfig options: crates.\"nested_crates\".doc.features. The docs have the features of `build`; other features need a generated Cargo.nix." ]
      [ "crate2nix: JSON mode ignores these crate2nixConfig options: localCrates.checks.docs, localCrates.doc.features. Checks and test runs need a generated Cargo.nix. The docs have the features of `build`; other features need a generated Cargo.nix." ]
      [ ]
    ];
  };

  # The warning is printed when a crate is built or the config is inspected.
  testPrintsWarning = {
    expr = map
      (use: map (warnsWhen use) [
        { localCrates.checks.clippy.enable = true; }
        { crates.nested_crates.test.run."*".flags = [ "a" ]; }
        { baseConfig = "0.16"; }
        { localCrates.capLints = "warn"; }
      ]) [
      building
      (cargoNix: cargoNix.workspaceMembers.nested_crates.testBuildOnly.crateName)
      (cargoNix: cargoNix.crate2nixConfig)
      (cargoNix: cargoNix.crate2nixConfigLayers)
    ];
    expected = lib.genList (_: [ true true false false ]) 4;
  };

  # Finding the settings to warn about doesn't fail: a conflict in one layer
  # that a more specific layer resolves is fine, and the config can be
  # inspected with values that can't be evaluated.
  testWarningDoesntFail = {
    expr =
      let
        conflict = (jsonWith {
          crate2nixConfig = [
            { crates.nested_crates.checks.clippy.enable = true; }
            { crates.nested_crates.checks.clippy.enable = false; }
            { crates."nested_crates@0.1.0".checks.clippy.enable = lib.mkForce true; }
          ];
        });
        broken = jsonWith {
          crate2nixConfig = {
            localCrates.capLints = "warn";
            localCrates.checks.tests.enable = "yes";
            localCrates.test.run."*".inputs = [ (throw "broken") ];
          };
        };
      in
      {
        conflict = building conflict;
        conflictWarnings = conflict.crate2nixConfigIgnoredWarnings;
        broken = broken.crate2nixConfigLayers.localCrates.capLints;
        brokenWarnings = broken.crate2nixConfigIgnoredWarnings;
      };
    expected = {
      conflict = "nested_crates";
      conflictWarnings = warning "crates.\"nested_crates\".checks.clippy, crates.\"nested_crates@0.1.0\".checks.clippy";
      broken = "warn";
      brokenWarnings = warning "localCrates.checks.tests, localCrates.test.run";
    };
  };

  # A base config enables the `tests` check in Cargo.nix only: the user
  # couldn't do anything about a warning.
  testNoWarningForBaseConfig = {
    expr = lib.genAttrs configLib.baseConfigNames (baseConfig: {
      alone = warningsOf { inherit baseConfig; };
      withOwnCheck = warningsOf { inherit baseConfig; crates.nested_crates.checks.clippy.enable = true; };
    });
    expected = lib.genAttrs configLib.baseConfigNames (_: {
      alone = [ ];
      withOwnCheck = warning "crates.\"nested_crates\".checks.clippy";
    });
  };

  testNoWarningWhenNothingIsSet = {
    expr = map warningsOf [
      [ ]
      { }
      { localCrates = { }; crates.nested_crates = { }; }
      # These apply in JSON mode.
      {
        localCrates.test.build.extraRustcOpts = [ "--cfg" "a" ];
        localCrates.buildPlatform.extraRustcOpts = [ "--cfg" "b" ];
        localCrates.targetPlatform.extraRustcOpts = [ "--cfg" "c" ];
      }
      # Defined, but without a setting, e.g. for another platform.
      {
        localCrates.checks = lib.mkIf false { clippy.enable = true; };
        allCrates.test.run."*".inputs = lib.optionals false [ pkgs.hello ];
        crates.nested_crates.test.run.lib."*" = lib.mkIf false { preRun = "true"; };
      }
      # What JSON mode does anyway.
      {
        baseConfig = "0.16";
        crates.nested_crates.checks.tests.enable = false;
        crates.nested_crates.checks.clippy = { enable = false; tests = true; };
        crates.nested_crates.test.run.integration.slow.enable = false;
      }
    ];
    expected = lib.genList (_: [ ]) 6;
  };
}
