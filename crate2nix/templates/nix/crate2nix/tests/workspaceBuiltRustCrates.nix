{ lib, pkgs, crate2nix }:
let
  # Two workspace members share a dependency, through different features;
  # member_a has a dev-dependency.
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crateConfigs = lib.mapAttrs crate {
    "member_a" = {
      dependencies = [
        { name = "shared"; packageId = "shared"; features = [ "a" ]; }
      ];
      devDependencies = [
        { name = "dev_only"; packageId = "dev_only"; }
      ];
    };
    "member_b" = {
      dependencies = [
        { name = "shared"; packageId = "shared"; features = [ "b" ]; }
      ];
    };
    "shared" = {
      dependencies = [
        { name = "leaf"; packageId = "leaf"; }
      ];
      features = {
        "a" = [ ];
        "b" = [ ];
      };
    };
    "leaf" = { };
    "dev_only" = { };
  };
  memberIds = [ "member_a" "member_b" ];

  # Returns the config passed to buildRustCrate in place of a derivation.
  plain = crateConfig: crateConfig;
  # Like `plain`, but every call returns a distinct value: attribute sets
  # containing a function only compare equal if they are the same value, so
  # `==` tells whether two members share an instance.
  marked = crateConfig: crateConfig // { instance = x: x; };

  # The template functions as included in a Cargo.nix with these crates, with
  # `buildRustCrate` as the default buildRustCrate.
  crate2nixWith = featureUnification: buildRustCrate: crate2nixWithArgs {
    buildRustCrateForPkgs = _: buildRustCrate;
    inherit featureUnification;
  };
  crate2nixWithArgs = args: pkgs.callPackage ./cargoNixInternal.nix ({
    crates = crateConfigs;
    rootFeatures = [ "default" ];
    workspaceMemberIds = memberIds;
    buildRustCrateForPkgs = _: withOverrides pkgs.defaultCrateOverrides;
    featureUnification = "workspace";
  } // args);
  # Like `marked`, and records the names of the crate overrides that
  # buildRustCrate is overridden with, without forcing them.
  withOverrides = overrides: {
    __functor = _: crateConfig: crateConfig // {
      overrides = builtins.attrNames overrides;
      instance = x: x;
    };
    override = { defaultCrateOverrides }: withOverrides defaultCrateOverrides;
  };
  named = name: lib.findFirst (d: d.crateName == name) (throw "no ${name}");
  # member_a's dev-dependency depends back on member_a: the test build of
  # member_a with `featureUnification` evaluates (no infinite recursion), and
  # the dev-dependency links member_a without its dev-dependencies.
  devDependencyCycle = featureUnification: args: {
    expr =
      let
        c = crate2nixWithArgs {
          inherit featureUnification;
          buildRustCrateForPkgs = _: plain;
          crates = crateConfigs // {
            dev_only = crateConfigs.dev_only // {
              dependencies = [{ name = "member_a"; packageId = "member_a"; }];
            };
          };
        };
        tested = (c.builtRustCratesWithFeatures ({
          packageId = "member_a";
          features = [ "default" ];
          runTests = true;
        } // args)).crates.member_a;
      in
      map (d: d.crateName) (named "member_a" (named "dev_only" tested.dependencies).dependencies).dependencies;
    expected = [ "shared" ];
  };
  # The crates of each member's build, as `.build` builds them, or with
  # other arguments `args`.
  memberCrates =
    featureUnification: buildRustCrate: runTests: args:
    let
      c = crate2nixWith featureUnification buildRustCrate;
    in
    lib.genAttrs memberIds (
      packageId:
      (c.builtRustCratesWithFeatures ({
        inherit packageId runTests;
        features = [ "default" ];
      } // args)).crates
    );
  sharesCrates =
    crates: {
      shared = crates.member_a.shared == crates.member_b.shared;
      leaf = crates.member_a.leaf == crates.member_b.leaf;
    };
  shares = { shared = true; leaf = true; };
  doesNotShare = { shared = false; leaf = false; };
  # Passing buildRustCrateForPkgsFunc, even the default one, bypasses the
  # shared crates.
  unshared = { buildRustCrateForPkgsFunc = _: plain; };
in
{
  # With featureUnification = "workspace", the members' builds share their
  # crates, also in test builds ...
  testWorkspaceMembersShareCrates = {
    expr = map (runTests: sharesCrates (memberCrates "workspace" marked runTests { })) [ false true ];
    expected = [ shares shares ];
  };

  # ... and are the same as without sharing.
  testWorkspaceSharedSameAsUnshared = {
    expr = map (runTests: memberCrates "workspace" plain runTests { }) [ false true ];
    expected = map (runTests: memberCrates "workspace" plain runTests unshared) [ false true ];
  };

  testWorkspaceSharedFeatures = {
    expr = (memberCrates "workspace" plain false { }).member_a.shared.features;
    expected = [ "a" "b" ];
  };

  # Only the tested member gets its dev-dependencies, in the shared crates as
  # without sharing.
  testWorkspaceSharedDevDependencies = {
    expr = map (crates: map (d: d.crateName) crates.member_a.dependencies) [
      (memberCrates "workspace" plain false { }).member_a
      (memberCrates "workspace" plain true { }).member_a
      (memberCrates "workspace" plain true { }).member_b
    ];
    expected = [
      [ "shared" ]
      [ "shared" "dev_only" ]
      [ "shared" ]
    ];
  };

  # Members do not share crates when their features may differ ...
  testPackageMembersDoNotShareCrates = {
    expr = sharesCrates (memberCrates "package" marked false { });
    expected = doesNotShare;
  };

  testOtherFeaturesDoNotShareCrates = {
    expr = sharesCrates (memberCrates "workspace" marked false { features = [ "other" ]; });
    expected = doesNotShare;
  };

  # ... or when they are built differently.
  testOwnBuildRustCrateDoesNotShareCrates = {
    expr = sharesCrates (memberCrates "workspace" plain false { buildRustCrateForPkgsFunc = _: marked; });
    expected = doesNotShare;
  };

  testOwnCrateConfigsDoNotShareCrates = {
    expr = sharesCrates (memberCrates "workspace" marked false { inherit crateConfigs; });
    expected = doesNotShare;
  };

  # `.build` (buildRustCrateWithFeatures) shares unless overridden.
  testBuildShares = {
    expr =
      let
        c = crate2nixWith "workspace" marked;
        sharedOf = args: lib.head (c.buildRustCrateWithFeatures args).dependencies;
      in
      [
        (sharedOf { packageId = "member_a"; } == sharedOf { packageId = "member_b"; })
        (sharedOf { packageId = "member_a"; buildRustCrateForPkgsFunc = _: marked; }
          == sharedOf { packageId = "member_b"; buildRustCrateForPkgsFunc = _: marked; })
      ];
    expected = [ true false ];
  };

  # `.build.override { crateOverrides = … }` applies the overrides and only
  # shares when they are the default ones.
  testCrateOverrides =
    let
      c = crate2nixWithArgs { };
      sharedOf = args: named "shared" (c.buildRustCrateWithFeatures args).dependencies;
      defaultShared = sharedOf { packageId = "member_b"; };
      custom = sharedOf { packageId = "member_a"; crateOverrides = { custom = _: { }; }; };
      explicitDefault = sharedOf { packageId = "member_a"; crateOverrides = pkgs.defaultCrateOverrides; };
    in
    {
      expr = {
        customOverrides = custom.overrides;
        customShared = custom == defaultShared;
        explicitDefaultShared = explicitDefault == defaultShared;
      };
      expected = {
        customOverrides = [ "custom" ];
        customShared = false;
        explicitDefaultShared = true;
      };
    };

  # Deciding whether to share does not force the crate overrides.
  testCrateOverridesNotForced = {
    expr =
      let
        c = crate2nixWithArgs {
          defaultCrateOverrides = pkgs.defaultCrateOverrides // { unrelated = throw "forced"; };
        };
      in
      map (d: d.crateName) (c.buildRustCrateWithFeatures { packageId = "member_a"; }).dependencies;
    expected = [ "shared" ];
  };

  # A dev-dependency that depends back on the tested member gets the member
  # without its dev-dependencies, as with cargo.
  testDevDependencyCycle = devDependencyCycle "workspace" { };
  # Without the shared crates, as with other features or overrides.
  testDevDependencyCycleUnshared = devDependencyCycle "workspace" unshared;
  testDevDependencyCyclePackage = devDependencyCycle "package" { };

  # allWorkspaceMembers uses the same shared crates.
  testWorkspaceBuiltRustCratesIsMemberBuild = {
    expr =
      let
        c = crate2nixWith "workspace" marked;
      in
      c.workspaceBuiltRustCrates.build.crates.member_a
      == (c.builtRustCratesWithFeatures {
        packageId = "member_a";
        features = [ "default" ];
        runTests = false;
      }).crates.member_a;
    expected = true;
  };
}
