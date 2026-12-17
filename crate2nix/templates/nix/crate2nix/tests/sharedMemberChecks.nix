{ lib, pkgs, crate2nix }:
let
  # Three workspace members sharing dependencies, with features of their
  # own for `common`, a proc-macro and a build dependency that depend on
  # `common` as well, and a dev-dependency of `a` that depends back on `a`
  # (a dev-dependency cycle).
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  member = name: attrs: crate name ({
    localCrate = { relativePath = name; };
    workspace_member = name;
    sourceRoots = [ "src/lib.rs" ];
    hasLib = true;
    integrationTestNames = [ "it" ];
  } // attrs);
  crates = {
    "a" = member "a" {
      dependencies = [
        { name = "common"; packageId = "common"; }
        { name = "pm"; packageId = "pm"; }
      ];
      devDependencies = [
        { name = "dev"; packageId = "dev"; }
      ];
    };
    "b" = member "b" {
      dependencies = [
        { name = "common"; packageId = "common"; features = [ "extra" ]; }
        { name = "a"; packageId = "a"; }
      ];
      buildDependencies = [
        { name = "helper"; packageId = "helper"; }
      ];
      devDependencies = [
        { name = "dev"; packageId = "dev"; }
      ];
    };
    "c" = member "c" {
      dependencies = [
        { name = "common"; packageId = "common"; }
      ];
    };
    "common" = crate "common" {
      dependencies = [
        { name = "leaf"; packageId = "leaf"; }
      ];
      features = {
        "default" = [ ];
        "extra" = [ ];
        "host" = [ ];
      };
    };
    "pm" = crate "pm" {
      procMacro = true;
      dependencies = [
        { name = "common"; packageId = "common"; features = [ "host" ]; }
      ];
    };
    "helper" = crate "helper" {
      dependencies = [
        { name = "common"; packageId = "common"; features = [ "host" ]; }
      ];
    };
    "dev" = crate "dev" {
      dependencies = [
        { name = "a"; packageId = "a"; }
        { name = "leaf"; packageId = "leaf"; }
      ];
    };
    "leaf" = crate "leaf" { };
  };
  members = { a = "a"; b = "b"; c = "c"; };

  # crate2nix's buildRustCrate, which supports all checks: real derivations.
  buildRustCrateForPkgs = (import ../../../../../nix/build-rust-crate { }).buildRustCrateForPkgs;

  allChecks = {
    localCrates.checks = {
      tests.enable = true;
      doctests.enable = true;
      clippy = { enable = true; tests = true; };
      fmt.enable = true;
      testTargets.enable = true;
    };
  };

  crate2nixWith = args: modules: pkgs.callPackage ./cargoNixInternal.nix ({
    inherit crates buildRustCrateForPkgs;
    rootFeatures = [ "default" ];
    workspaceMemberIds = builtins.attrValues members;
    crate2nixConfigModules = [ allChecks ] ++ modules;
  } // args);

  drvPaths = lib.mapAttrs (_: drv: drv.drvPath);
  # The drvPaths of the checks of all members: shared, and as `checks` of
  # Cargo.nix has them, each member on its own.
  compare = args: modules:
    let
      c = crate2nixWith args modules;
      shared = drvPaths (c.sharedMemberChecks members);
      unshared = drvPaths (c.flatChecks (lib.mapAttrs (_: packageId: { checks = c.memberChecks packageId; }) members));
    in
    {
      expr = {
        names = builtins.attrNames shared;
        same = shared == unshared;
      };
      expected = {
        names = builtins.attrNames unshared;
        same = true;
      };
    };
  # The same with the derivations of `builtRustCratesForRoots`: those of
  # `allWorkspaceMembers`, and of the test graphs.
  compareRoots = args: modules: runTests:
    let
      c = crate2nixWith args modules;
      packageIds = builtins.attrValues members;
      shared = c.builtRustCratesForRoots {
        inherit packageIds runTests;
        features = [ "default" ];
        buildRustCrateForPkgsFunc = c.buildRustCrateForPkgsWithOverrides pkgs.defaultCrateOverrides;
      };
      unshared = lib.genAttrs packageIds (packageId: (c.builtRustCratesWithFeatures {
        inherit packageId runTests;
        features = [ "default" ];
      }).crates.${packageId});
    in
    {
      expr = drvPaths shared;
      expected = drvPaths unshared;
    };
  # The same for the test builds of `allWorkspaceMembersTestBuildOnly`:
  # those of `testBuildOnly`.
  compareTestBuilds = args: modules:
    let
      c = crate2nixWith args modules;
      shared = drvPaths (c.sharedMemberTestBuilds members);
      unshared = lib.mapAttrs
        (_: packageId: (c.buildRustCrateWithFeatures {
          inherit packageId;
          buildTests = true;
        }).drvPath)
        members;
    in
    {
      expr = shared;
      expected = unshared;
    };

  cross = pkgs.pkgsCross.aarch64-multiplatform;
in
{
  testSharedChecksNames = {
    expr = builtins.attrNames ((crate2nixWith { } [ ]).sharedMemberChecks members);
    expected = lib.concatMap
      (m: map (check: "${m}-${check}") [ "clippy" "clippyTests" "doctests" "fmt" "test-integration-it" "test-lib-${m}" "tests" ])
      [ "a" "b" "c" ];
  };
  testSharedChecks = compare { } [ ];
  # The shared `clippyTests` checks are those of a builder with `checkOnly`:
  # the test targets of the member, checked without code generation.
  testSharedChecksClippyTestsCheckOnly =
    let
      checks = (crate2nixWith { } [ ]).sharedMemberChecks members;
    in
    {
      expr = map
        (m: {
          inherit (checks."${m}-clippyTests") name;
          checkOnly = lib.hasInfix "--emit=metadata" checks."${m}-clippyTests".buildPhase;
        }) [ "a" "b" "c" ];
      expected = map
        (m: {
          name = "rust_${m}-1.0.0-test-clippy";
          checkOnly = true;
        }) [ "a" "b" "c" ];
    };
  testSharedChecksTestBuild = compare { } [{
    allCrates.test.build.extraRustcOpts = [ "--cfg=test_build" ];
    crates.common.test.build.env.CRATE2NIX_TEST = "1";
  }];
  testSharedChecksBuildPlatform = compare { } [{
    allCrates.buildPlatform.extraRustcOpts = [ "--cfg=build_platform" ];
  }];
  testSharedChecksOverrides = compare
    {
      defaultCrateOverrides = pkgs.defaultCrateOverrides // {
        common = attrs: { CRATE2NIX_OVERRIDE = "common"; };
        a = attrs: { CRATE2NIX_OVERRIDE = "a"; };
      };
    } [ ];
  testSharedChecksManifestDirInStore = compare { } [{
    crates.a.test.manifestDirInStore = false;
  }];
  testSharedChecksOnlySomeMembers = compare { } [{
    crates.c.checks = lib.mkForce { tests.enable = false; doctests.enable = false; clippy = { enable = true; tests = false; }; };
  }];
  testSharedChecksResolver2 = compare { resolverVersion = "2"; } [ ];
  testSharedChecksPanicAbort = compare
    {
      applyCargoProfiles = true;
      profilesFromCargoToml = {
        dev = { panic = "abort"; };
        release = { panic = "abort"; };
        test.inherits = "dev";
        bench.inherits = "release";
      };
    } [ ];
  testSharedChecksBuildOverride = compare
    {
      applyCargoProfiles = true;
      profilesFromCargoToml = {
        dev = { };
        release = { build-override.opt-level = 0; };
        test.inherits = "dev";
        bench.inherits = "release";
      };
    } [ ];
  testSharedChecksTestProfile = compare
    {
      release = false;
      applyCargoProfiles = true;
      profilesFromCargoToml = {
        dev = { };
        release = { };
        test = { inherits = "dev"; opt-level = 1; };
        bench.inherits = "release";
      };
    } [ ];
  testSharedChecksWorkspace = compare { featureUnification = "workspace"; } [ ];
  testSharedChecksCross = compare
    {
      pkgs = cross;
      inherit (cross) stdenv fetchurl;
    } [{
    allCrates.test.build.extraRustcOpts = [ "--cfg=test_build" ];
  }];
  testSharedChecksCrossBuildPlatform = compare
    {
      pkgs = cross;
      inherit (cross) stdenv fetchurl;
    } [{
    allCrates.buildPlatform.extraRustcOpts = [ "--cfg=build_platform" ];
  }];

  testSharedTestBuilds = compareTestBuilds { } [ ];
  testSharedTestBuildsTestBuild = compareTestBuilds { } [{
    allCrates.test.build.extraRustcOpts = [ "--cfg=test_build" ];
    crates.common.test.build.env.CRATE2NIX_TEST = "1";
  }];
  testSharedTestBuildsManifestDirInStore = compareTestBuilds { } [{
    crates.a.test.manifestDirInStore = false;
  }];
  testSharedTestBuildsWorkspace = compareTestBuilds { featureUnification = "workspace"; } [ ];
  testSharedTestBuildsCross = compareTestBuilds
    {
      pkgs = cross;
      inherit (cross) stdenv fetchurl;
    } [ ];

  testSharedRootsBuild = compareRoots { } [ ] false;
  testSharedRootsTests = compareRoots { } [ ] true;
  testSharedRootsTestBuild = compareRoots { } [{
    allCrates.test.build.extraRustcOpts = [ "--cfg=test_build" ];
  }]
    true;
  # Only build roots: the test profile isn't evaluated.
  testSharedRootsBuildWithoutTestProfile = compareRoots
    {
      release = false;
      applyCargoProfiles = true;
      profilesFromCargoToml = { dev = { }; release = { }; };
    } [ ]
    false;
  testSharedRootsCross = compareRoots
    {
      pkgs = cross;
      inherit (cross) stdenv fetchurl;
    } [ ]
    true;
}
