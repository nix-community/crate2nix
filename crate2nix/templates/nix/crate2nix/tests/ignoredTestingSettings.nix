# The errors and warnings for `checks` and `test.run` settings of
# crate2nixConfig that can't apply to any workspace member. The `tests` and
# `doctests` checks themselves report unknown targets in `crates.<member>`,
# see tests.nix ("test_run_unknown_targets").
{ lib, pkgs, crate2nix }:
let
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  local = name: attrs: crate name ({
    localCrate = { relativePath = "/${name}"; src = /fake/src + "/${name}"; };
  } // attrs);
  crates = {
    "pkg_app" = local "my-app" {
      crateBin = [{ name = "server"; path = "src/main.rs"; requiredFeatures = [ "server" ]; }];
      testTargets = [
        { name = "api"; path = "tests/api.rs"; requiredFeatures = [ ]; }
        { name = "gated"; path = "tests/gated.rs"; requiredFeatures = [ "extra" ]; }
      ];
      dependencies = [
        { name = "dep"; packageId = "pkg_dep"; }
        { name = "path_dep"; packageId = "pkg_path_dep"; }
      ];
    };
    # A member whose files are there, but whose targets Cargo.nix doesn't
    # record: `manual` has `test = false`.
    "pkg_files" = local "files" {
      localCrate = { relativePath = ""; src = ../../../../../sample_projects/test_targets; };
    };
    "pkg_dep" = crate "dep" { version = "1.2.3"; };
    "pkg_dep2" = crate "dep" { version = "2.0.0"; };
    # The same name as a member, from a registry.
    "pkg_files_registry" = crate "files" { version = "0.9.0"; };
    "pkg_path_dep" = local "path_dep" { };
  };
  resolvedWith = args: crate2nixConfig: (pkgs.callPackage ./cargoNixInternal.nix ({
    inherit crates;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "pkg_app" "pkg_files" ];
    crate2nixConfigModules = lib.toList crate2nixConfig;
  } // args)).crate2nixConfigResolved;
  resolved = resolvedWith { };
  reportsOf = resolved: { inherit (resolved) errors warnings; };
  reports = crate2nixConfig: reportsOf (resolved crate2nixConfig);
  silent = { errors = [ ]; warnings = [ ]; };
  # All in one warning, so that it is printed once.
  warning = lines: {
    errors = [ ];
    warnings = [
      ("crate2nix: these settings of crate2nixConfig have no effect:"
        + lib.concatMapStrings (line: "\n  * ${line}") lines)
    ];
  };
  error = lines: { errors = lines; warnings = [ ]; };
  from = "(in `<unknown-file>`)";
  onlyMembers = "only workspace members have checks, test runs, examples and benchmarks, but the key matches only";
  inNone = layer: "only workspace members have checks, test runs, examples and benchmarks, and none of them is in `${layer}`.";
  fails = value: !(builtins.tryEval (builtins.seq value true)).success;
in
{
  # `crates.<key>` that only matches crates that aren't members: a
  # dependency, or a local crate outside of the workspace.
  testErrorForNonMembers = {
    expr = map reports [
      { crates.dep.checks.tests.enable = true; }
      { crates."dep@1".checks.clippy = { enable = true; tests = true; }; crates."dep@1".checks.doctests.enable = lib.mkDefault true; }
      { crates.path_dep.checks.clippy.args = [ "-Dwarnings" "-Wclippy::pedantic" ]; }
      { crates.dep.checks.fmt.enable = true; }
      { crates.dep.checks.testTargets.enable = true; }
      { crates."files@0.9".test.run."*".flags = [ "a" ]; }
      { crates.dep.test.run.integration.api.env.A = "1"; }
      { crates.dep.test = { engine = "nextest"; nextest.profile = "ci"; }; }
      { crates.dep = { checks.testGroups.enable = true; test.groups.a.filter = "all()"; }; }
    ];
    expected = map error [
      [ "`crates.\"dep\".checks.tests` ${from}: ${onlyMembers} `dep@1.2.3`, `dep@2.0.0`." ]
      [ "`crates.\"dep@1\".checks.clippy`, `crates.\"dep@1\".checks.doctests` ${from}: ${onlyMembers} `dep@1.2.3`." ]
      [ "`crates.\"path_dep\".checks.clippy` ${from}: ${onlyMembers} `path_dep@1.0.0`." ]
      [ "`crates.\"dep\".checks.fmt` ${from}: ${onlyMembers} `dep@1.2.3`, `dep@2.0.0`." ]
      [ "`crates.\"dep\".checks.testTargets` ${from}: ${onlyMembers} `dep@1.2.3`, `dep@2.0.0`." ]
      [ "`crates.\"files@0.9\".test.run` ${from}: ${onlyMembers} `files@0.9.0`." ]
      [ "`crates.\"dep\".test.run` ${from}: ${onlyMembers} `dep@1.2.3`, `dep@2.0.0`." ]
      [ "`crates.\"dep\".test.engine`, `crates.\"dep\".test.nextest` ${from}: ${onlyMembers} `dep@1.2.3`, `dep@2.0.0`." ]
      [ "`crates.\"dep\".checks.testGroups`, `crates.\"dep\".test.groups` ${from}: ${onlyMembers} `dep@1.2.3`, `dep@2.0.0`." ]
    ];
  };

  # The errors fail the checks of the members, too.
  testErrorFails = {
    expr = map (config: fails ((resolved config).checksFor "pkg_app")) [
      { crates.dep.checks.tests.enable = true; }
      { crates.dep.checks.tests.enable = false; }
    ];
    expected = [ true false ];
  };

  testNoErrorForMembers = {
    expr = map reports [
      { crates.my-app.checks.tests.enable = true; }
      { crates."my-app@1".test.run."*".flags = [ "a" ]; }
      # Matches a member and another crate.
      { crates.files.checks.clippy.enable = true; }
      # Single targets: the checks report them, with tests.json.
      { crates.my-app.test.run.integration.typo.flags = [ "a" ]; }
      # Nothing to ignore.
      { crates.dep.checks.tests.enable = false; }
      { crates.dep.checks.clippy = { enable = false; args = [ ]; }; }
      { crates.dep = { checks = { }; test.run = { }; }; }
      { crates.dep.checks = lib.mkIf false { tests.enable = true; }; }
      { crates.dep.test.run."*".inputs = lib.optionals false [ pkgs.hello ]; }
      { crates.dep.test.run.integration.slow.enable = false; }
      # These apply to any crate.
      { crates.dep.extraRustcOpts = [ "a" ]; crates.dep.test.build.extraRustcOpts = [ "b" ]; }
    ];
    expected = lib.genList (_: silent) 11;
  };

  # Groups without the check that runs them, unless it is disabled on purpose.
  testWarnsForGroupsWithoutCheck = {
    expr = map (config: map (w: builtins.match ".*`(.*)\\.test\\.groups`.*has no effect without.*" w) (reports config).warnings) [
      { crates.my-app.test.groups.a.filter = "all()"; }
      { localCrates.test.groups.rest.partitions = 2; }
      { crates.my-app.test.groups.a.filter = "all()"; localCrates.checks.testGroups.enable = true; }
      { localCrates.test.groups.rest.partitions = 2; crates.my-app.checks.testGroups.enable = true; }
      { crates.my-app.test.groups.a.filter = "all()"; crates.my-app.checks.testGroups.enable = false; }
    ];
    expected = [ [ [ "crates.\"my-app\"" ] ] [ [ "localCrates" ] ] [ ] [ ] [ ] ];
  };

  testWarnsForDependencyCrates = {
    expr = map reports [
      { dependencyCrates.checks.tests.enable = true; }
      {
        dependencyCrates.checks.clippy.enable = true;
        dependencyCrates.test.run.integration.api.flags = [ "a" ];
      }
      { dependencyCrates.checks.tests.enable = false; dependencyCrates.test.run."*".enable = false; }
      { dependencyCrates.capLints = "warn"; }
    ];
    expected = [
      (warning [ "`dependencyCrates.checks.tests` ${from}: ${inNone "dependencyCrates"}" ])
      (warning [ "`dependencyCrates.checks.clippy`, `dependencyCrates.test.run` ${from}: ${inNone "dependencyCrates"}" ])
      silent
      silent
    ];
  };

  # With out-of-tree `sources`, the members aren't local crates. The check
  # that a base config enables for `localCrates` isn't the user's setting.
  testMembersThatArentLocal = {
    expr = map (config: reportsOf (resolvedWith { workspaceMemberIds = [ "pkg_dep" ]; } config)) [
      {
        baseConfig = "0.16";
        dependencyCrates.checks.tests.enable = true;
        dependencyCrates.test.run.integration.any.flags = [ "a" ];
        crates.dep.checks.clippy.enable = true;
      }
      { localCrates.checks.tests.enable = true; }
    ];
    expected = [
      silent
      (warning [ "`localCrates.checks.tests` ${from}: ${inNone "localCrates"}" ])
    ];
  };

  testWarnsForUnknownTargets = {
    expr = map reports [
      { localCrates.test.run.integration.apii.flags = [ "a" ]; }
      {
        allCrates.test.run.bins.client.env.A = "1";
        # The library is called `my_app`.
        localCrates.test.run.lib.my-app.preRun = "true";
        localCrates.test.run.doc.other.enable = true;
      }
    ];
    expected = [
      (warning [ "`localCrates.test.run.integration.apii` ${from}: neither Cargo.nix nor the sources have this test target for a workspace member in `localCrates`. Did you mean `api`?" ])
      (warning [
        "`allCrates.test.run.bins.client` ${from}: neither Cargo.nix nor the sources have this test target for a workspace member."
        "`localCrates.test.run.doc.other` ${from}: neither Cargo.nix nor the sources have this test target for a workspace member in `localCrates`."
        "`localCrates.test.run.lib.my-app` ${from}: neither Cargo.nix nor the sources have this test target for a workspace member in `localCrates`. Did you mean `my_app`?"
      ])
    ];
  };

  testNoWarning = {
    expr = map reports [
      [ ]
      { baseConfig = "0.16"; }
      # One member has the target, whatever the features.
      { localCrates.test.run.integration.api.flags = [ "a" ]; }
      { localCrates.test.run.integration.gated.flags = [ "a" ]; }
      { allCrates.test.run.bins.server.flags = [ "a" ]; }
      { localCrates.test.run.lib.my_app.flags = [ "a" ]; allCrates.test.run.doc.files.flags = [ "a" ]; }
      # Not in Cargo.nix, but the file is there.
      { localCrates.test.run.integration.manual.flags = [ "a" ]; }
      # For all crates and all targets.
      {
        allCrates.checks = { tests.enable = true; doctests.enable = true; clippy = { enable = true; tests = true; args = [ ]; }; };
        allCrates.test.run."*".flags = [ "a" ];
        allCrates.test.run.integration."*".flags = [ "a" ];
      }
      { localCrates.test.run.integration.typo.enable = false; }
      { localCrates.test.run.integration.typo.inputs = lib.optionals false [ pkgs.hello ]; }
      { localCrates.test.run.integration.typo = lib.mkIf false { flags = [ "a" ]; }; }
      # The source of the tests is another one, with unknown targets.
      { localCrates.test.run.integration.typo.flags = [ "a" ]; crates.my-app.test.build.src = /fake/other; }
      # Hooks and patches may add tests.
      { localCrates.test.run.integration.typo.flags = [ "a" ]; crates.my-app.preConfigure = "cp a tests/typo.rs"; }
      { localCrates.test.run.integration.typo.flags = [ "a" ]; localCrates.test.build.preBuild = "cp a tests/typo.rs"; }
      { localCrates.test.run.integration.typo.flags = [ "a" ]; localCrates.patches = [ /fake/patch ]; }
    ];
    expected = lib.genList (_: silent) 15;
  };

  # A crate override may add tests, too, and so may the `buildPlatform`
  # settings of a proc-macro, but not those of another crate.
  testOtherChangesOfTheSource = {
    expr =
      let
        typo.localCrates.test.run.integration.typo.flags = [ "a" ];
        patch = { localCrates.buildPlatform.patches = [ /fake/patch ]; };
        procMacro.crates = crates // { pkg_app = crates.pkg_app // { procMacro = true; }; };
        warns = args: config: (resolvedWith args config).warnings != [ ];
      in
      {
        override = warns { defaultCrateOverrides.my-app = _: { }; } typo;
        otherOverride = warns { defaultCrateOverrides.dep = _: { }; } typo;
        procMacro = warns procMacro [ typo patch ];
        notProcMacro = warns { } [ typo patch ];
      };
    expected = { override = false; otherOverride = true; procMacro = false; notProcMacro = true; };
  };

  # A source that isn't a path, e.g. a derivation, isn't built to look for
  # the file, and a broken one isn't an error here.
  testOtherSources = {
    expr = map
      (src: reportsOf (resolvedWith
        {
          crates = crates // {
            pkg_app = crates.pkg_app // { localCrate = { relativePath = "/app"; inherit src; }; };
          };
        }
        { localCrates.test.run.integration.typo.flags = [ "a" ]; })) [
      (pkgs.runCommand "not-built" { } "exit 1")
      (throw "broken")
    ];
    expected = [ silent silent ];
  };

  # Broken settings keep their errors: looking for settings to report
  # doesn't fail, not even for a conflict that another layer resolves, and
  # ignores `inputs` that nothing needs.
  testDoesntFail = {
    expr =
      let
        conflict = resolved [
          { localCrates.checks.clippy.enable = true; }
          { localCrates.checks.clippy.enable = false; }
          { crates.my-app.checks.clippy.enable = lib.mkForce true; }
          { crates.files.checks.clippy.enable = lib.mkForce false; }
        ];
        broken = resolved {
          crates.dep.checks.tests.enable = "yes";
          localCrates.test.run.unit."*".flags = [ "a" ];
          dependencyCrates.test.run."*".enable = "no";
        };
        invalidKey = resolved { crates."dep:1.2.3".checks.tests.enable = true; };
        unknownKey = resolved { crates.depp.checks.tests.enable = true; };
        unknownOption = resolved { crates.dep.checks.test.enable = true; };
        # Arguments of cargo-nextest could leave tests out unnoticed.
        nextestArgs = resolved { localCrates.test.nextest.args = [ "-Enone()" ]; };
      in
      {
        conflict = reportsOf conflict;
        broken = reportsOf broken;
        invalidKey = invalidKey.errors;
        unknownKey = unknownKey.errors;
        unknownOption = lib.length unknownOption.errors;
        nextestArgs = map (lib.hasInfix "`localCrates.test.nextest.args`") nextestArgs.errors;
        brokenFails = fails (broken.checksFor "pkg_app");
      };
    expected = {
      conflict = silent;
      broken = silent;
      invalidKey = [ "`crates.\"dep:1.2.3\"`: use `@` between name and version, e.g. `crates.\"dep@1.2.3\"`." ];
      unknownKey = [ "`crates.\"depp\"`: there is no crate `depp` in Cargo.nix. Did you mean `dep`?" ];
      unknownOption = 1;
      nextestArgs = [ true ];
      brokenFails = true;
    };
  };

  # Which of the targets the checks look for in tests.json: only those in
  # `crates.<key>`.
  testTargetsFor = {
    expr =
      let
        config = resolved {
          localCrates.test.run.integration.api.flags = [ "a" ];
          crates.my-app.test.run.integration = {
            "*".flags = [ "a" ];
            api.flags = [ "b" ];
            disabled.enable = false;
          };
          crates."my-app@1".test.run.integration.api.env.A = "1";
          crates."my-app@1".test.run.bins.server.enable = true;
        };
      in
      map config.testTargetsFor [ "pkg_app" "pkg_files" ];
    expected = [
      {
        integration.api = [ "crates.\"my-app\"" "crates.\"my-app@1\"" ];
        bins.server = [ "crates.\"my-app@1\"" ];
        lib = { };
        doc = { };
      }
      { integration = { }; bins = { }; lib = { }; doc = { }; }
    ];
  };
}
