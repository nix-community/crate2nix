{ lib, pkgs, crate2nix }:
let
  # A workspace member with a dependency and a dev-dependency.
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crates = {
    "member" = crate "member" {
      localCrate = { relativePath = "/member"; src = /fake/src; };
      dependencies = [{ name = "dep"; packageId = "dep"; }];
      devDependencies = [{ name = "dev_dep"; packageId = "dev_dep"; }];
    };
    "dep" = crate "dep" { };
    "dev_dep" = crate "dev_dep" { };
  };

  # A stand-in for crate2nix's buildRustCrate: the "derivation" has the
  # arguments as `args`, and `override` and `overrideAttrs` change them.
  # `features`: the crate2nix-specific features that it supports.
  fakeCrateWith = features: args: {
    inherit args;
    name = args.name or "rust_${args.crateName}-${args.version}";
    crate2nix = { builder = "crate2nix"; inherit features; };
    override = f: fakeCrateWith features (args // f args);
    overrideAttrs = f: fakeCrateWith features (args // f (args // { name = (fakeCrateWith features args).name; }));
  };
  fakeCrate = fakeCrateWith [ "clippy" ];

  crate2nixWith = args: pkgs.callPackage ./cargoNixInternal.nix ({
    inherit crates;
    buildRustCrateForPkgs = _: fakeCrate;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "member" ];
  } // args);
  checksWith = args: modules: (crate2nixWith (args // { crate2nixConfigModules = modules; })).memberChecks "member";
  checks = checksWith { };
  enabled = [{ localCrates.checks.clippy = { enable = true; tests = true; }; }];

  # The arguments of the crate of a check, with the last of its
  # `extraRustcOpts` (the `args`).
  summary = crate: {
    inherit (crate.args) capLints;
    lastRustcOpt = lib.last crate.args.extraRustcOpts;
    useClippy = crate.args.useClippy or false;
    buildTests = crate.args.buildTests or false;
    dependencies = map (d: d.args.crateName) crate.args.dependencies;
    inherit (crate) name;
  };
  # What the crate of a check (`dropOpts` = 1, for its single `args`)
  # shares with the crate in the graph of `build` or of the tests.
  shared = dropOpts: crate: {
    inherit (crate.args) release features;
    extraRustcOpts = lib.take (lib.length crate.args.extraRustcOpts - dropOpts) crate.args.extraRustcOpts;
    dependencies = map (d: d.args.crateName) crate.args.dependencies;
  };
  member = args: runTests: ((crate2nixWith (args // { crate2nixConfigModules = enabled; })).builtRustCratesWithFeatures {
    packageId = "member";
    features = [ "default" ];
    inherit runTests;
  }).crates.member;

  # A crate2nixConfig library of an older crate2nix, without
  # `checks.clippy.tests` in the settings.
  olderConfigLib =
    let
      current = import ../config.nix { inherit lib; };
    in
    current // {
      resolve = args:
        let
          resolved = current.resolve args;
        in
        resolved // {
          checksFor = packageId:
            let
              all = resolved.checksFor packageId;
            in
            all // { clippy = builtins.removeAttrs all.clippy [ "tests" ]; };
        };
    };
in
{
  # `clippyTests` needs `clippy.enable` and `clippy.tests`.
  testClippyTestsEnabled = {
    expr = {
      none = builtins.attrNames (checks [{ localCrates.capLints = "warn"; }]);
      clippy = builtins.attrNames (checks [{ localCrates.checks.clippy.enable = true; }]);
      testsOnly = builtins.attrNames (checks [{ localCrates.checks.clippy.tests = true; }]);
      both = builtins.attrNames (checks enabled);
      workspace = builtins.attrNames (checksWith { featureUnification = "workspace"; } enabled);
      olderConfigLib = builtins.attrNames (checksWith { crate2nixConfigLib = olderConfigLib; } enabled);
    };
    expected = {
      none = [ ];
      clippy = [ "clippy" ];
      testsOnly = [ ];
      both = [ "clippy" "clippyTests" ];
      workspace = [ "clippy" "clippyTests" ];
      olderConfigLib = [ "clippy" ];
    };
  };

  # `clippyTests` compiles the test targets with clippy-driver and the
  # `args`, with the dev-dependencies; `clippy` the library and binaries
  # without them. `clippy` doesn't change with `tests`.
  testClippyTestsArguments =
    let
      args = [{ localCrates.checks.clippy = { enable = true; tests = true; args = [ "-Dclippy::pedantic" ]; }; }];
      both = checks args;
    in
    {
      expr = {
        clippy = summary both.clippy;
        clippyTests = summary both.clippyTests;
        clippyUnchanged =
          let
            without = (checks [{ localCrates.checks.clippy = { enable = true; args = [ "-Dclippy::pedantic" ]; }; }]).clippy;
          in
          summary without == summary both.clippy && shared 0 without == shared 0 both.clippy;
      };
      expected = {
        clippy = {
          capLints = "forbid";
          lastRustcOpt = "-Dclippy::pedantic";
          useClippy = true;
          buildTests = false;
          dependencies = [ "dep" ];
          name = "rust_member-1.0.0-clippy";
        };
        clippyTests = {
          capLints = "forbid";
          lastRustcOpt = "-Dclippy::pedantic";
          useClippy = true;
          buildTests = true;
          dependencies = [ "dep" "dev_dep" ];
          name = "rust_member-1.0.0-clippy";
        };
        clippyUnchanged = true;
      };
    };

  # With a builder that supports `checkOnly`, both checks only check the
  # member; its dependencies and dev-dependencies are built as usual.
  testClippyTestsCheckOnlyOnlyMember =
    let
      both = checksWith
        {
          buildRustCrateForPkgs = _: fakeCrateWith [ "clippy" "checkOnly" ];
        }
        enabled;
      checkOnly = crate: {
        member = crate.args.checkOnly or false;
        dependencies = map (d: d.args.checkOnly or false) crate.args.dependencies;
      };
    in
    {
      expr = {
        clippy = checkOnly both.clippy;
        clippyTests = checkOnly both.clippyTests;
        buildTests = both.clippyTests.args.buildTests;
      };
      expected = {
        clippy = { member = true; dependencies = [ false ]; };
        clippyTests = { member = true; dependencies = [ false false ]; };
        buildTests = true;
      };
    };

  # `clippyTests` builds as the crate in the test graph, `clippy` as in the
  # graph of `build`, with both kinds of feature unification.
  testClippyTestsGraph =
    let
      for = args:
        let
          both = checksWith args enabled;
        in
        {
          clippy = shared 1 both.clippy == shared 0 (member args false);
          clippyTests = shared 1 both.clippyTests == shared 0 (member args true);
        };
    in
    {
      expr = {
        package = for { };
        workspace = for { featureUnification = "workspace"; };
        debug = for { release = false; };
      };
      expected = {
        package = { clippy = true; clippyTests = true; };
        workspace = { clippy = true; clippyTests = true; };
        debug = { clippy = true; clippyTests = true; };
      };
    };

  # `test.build` settings reach `clippyTests`, as they reach the test build,
  # but not `clippy`.
  testClippyTestsTestBuild =
    let
      both = checks (enabled ++ [{ localCrates.test.build.extraRustcOpts = [ "--cfg" "test_build" ]; }]);
      hasCfg = crate: lib.elem "test_build" crate.args.extraRustcOpts;
    in
    {
      expr = {
        clippy = hasCfg both.clippy;
        clippyTests = hasCfg both.clippyTests;
      };
      expected = {
        clippy = false;
        clippyTests = true;
      };
    };

  # A dev-dependency that depends back on the member, with both kinds of
  # feature unification: `clippyTests` builds against the dev-dependency,
  # which uses the member's normal build (no clippy, no tests).
  testClippyTestsDevDependencyCycle =
    let
      cyclicCrates = crates // {
        "dev_dep" = crate "dev_dep" {
          dependencies = [{ name = "member"; packageId = "member"; }];
        };
      };
      for = featureUnification:
        let
          both = checksWith { crates = cyclicCrates; inherit featureUnification; } enabled;
          devDep = lib.findFirst (d: d.args.crateName == "dev_dep") null both.clippyTests.args.dependencies;
          memberOfDevDep = lib.head devDep.args.dependencies;
        in
        {
          clippyTests = summary both.clippyTests;
          memberOfDevDep = {
            inherit (memberOfDevDep.args) crateName;
            useClippy = memberOfDevDep.args.useClippy or false;
            buildTests = memberOfDevDep.args.buildTests or false;
          };
        };
      expected = {
        clippyTests = {
          capLints = "forbid";
          lastRustcOpt = "-Dwarnings";
          useClippy = true;
          buildTests = true;
          dependencies = [ "dep" "dev_dep" ];
          name = "rust_member-1.0.0-clippy";
        };
        memberOfDevDep = {
          crateName = "member";
          useClippy = false;
          buildTests = false;
        };
      };
    in
    {
      expr = {
        package = for "package";
        workspace = for "workspace";
      };
      expected = {
        package = expected;
        workspace = expected;
      };
    };
}
