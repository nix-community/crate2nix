{ pkgs, lib, crate2nix, stdenv }:
let
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crateConfigs = {
    "pkg_root_a" = crate "root_a" {
      dependencies = [
        { name = "common"; packageId = "pkg_common"; }
        { name = "lib_b"; packageId = "pkg_lib_b"; rename = "b_renamed"; }
      ];
      devDependencies = [
        { name = "dev_dep"; packageId = "pkg_dev_dep"; }
      ];
    };
    "pkg_root_b" = crate "root_b" {
      dependencies = [
        { name = "common"; packageId = "pkg_common"; features = [ "extra" ]; }
        { name = "macros"; packageId = "pkg_macros"; }
      ];
      buildDependencies = [
        { name = "helper"; packageId = "pkg_helper"; }
      ];
    };
    "pkg_root_c" = crate "root_c" {
      dependencies = [
        { name = "common"; packageId = "pkg_common"; }
      ];
    };
    "pkg_common" = crate "common" {
      dependencies = [
        { name = "leaf"; packageId = "pkg_leaf"; }
      ];
      features = {
        "default" = [ ];
        "extra" = [ ];
      };
    };
    "pkg_leaf" = crate "leaf" { };
    "pkg_lib_b" = crate "lib_b" { };
    "pkg_dev_dep" = crate "dev_dep" { };
    "pkg_helper" = crate "helper" {
      dependencies = [
        { name = "leaf"; packageId = "pkg_leaf"; }
      ];
    };
    "pkg_macros" = crate "macros" { procMacro = true; };
  };
  roots = [ "pkg_root_a" "pkg_root_b" "pkg_root_c" ];
  # Returns the config passed to `buildRustCrate` instead of a derivation, so
  # whole dependency trees can be compared.
  buildRustCrateForPkgsFunc = _: crateConfig: crateConfig;
  perRoot =
    runTests: packageId:
    (crate2nix.builtRustCratesWithFeatures {
      inherit packageId crateConfigs buildRustCrateForPkgsFunc runTests;
      features = [ "default" ];
    }).crates.${packageId};
  shared =
    runTests:
    crate2nix.builtRustCratesForRoots {
      inherit crateConfigs buildRustCrateForPkgsFunc runTests;
      packageIds = roots;
      features = [ "default" ];
    };
  perRootAll = runTests: lib.genAttrs roots (perRoot runTests);
  # The template functions as included in a Cargo.nix with these crates and
  # the roots as workspace members. Without explicit `crateConfigs`, the
  # builds of the members use the shared `workspaceMergedFeatures`.
  crate2nixFor = featureUnification: pkgs.callPackage ./cargoNixInternal.nix {
    crates = crateConfigs;
    rootFeatures = [ "default" ];
    workspaceMemberIds = roots;
    inherit featureUnification;
  };
  perMemberIn =
    featureUnification: runTests:
    lib.genAttrs roots (
      packageId:
      ((crate2nixFor featureUnification).builtRustCratesWithFeatures {
        inherit packageId buildRustCrateForPkgsFunc runTests;
        features = [ "default" ];
      }).crates.${packageId}
    );
  sharedIn =
    featureUnification: runTests:
    (crate2nixFor featureUnification).builtRustCratesForRoots {
      inherit buildRustCrateForPkgsFunc runTests;
      packageIds = roots;
      features = [ "default" ];
    };
  commonFeatures =
    root: map (d: d.features) (lib.filter (d: d.crateName == "common") root.dependencies);
  # Like `buildRustCrateForPkgsFunc`, but every call returns a distinct
  # value: attribute sets containing a function only compare equal if they
  # are the same value, so `==` tells whether two roots share an instance.
  instancesFunc = _: crateConfig: crateConfig // { instance = x: x; };
  dependencyNamed = name: root: lib.findFirst (d: d.crateName == name) null root.dependencies;
  leafOf = root: dependencyNamed "leaf" (dependencyNamed "common" root);
  sameInstances =
    roots:
    let
      a = roots.pkg_root_a;
      b = roots.pkg_root_b;
      c = roots.pkg_root_c;
    in
    {
      # The same features from root a and root c.
      common = dependencyNamed "common" a == dependencyNamed "common" c;
      # `leaf` below the two feature variants of `common`.
      leaf = leafOf a == leafOf b;
    };
in
{
  # The point of builtRustCratesForRoots: crates with the same inputs are
  # instantiated once for all roots ...
  testSharesInstances = {
    expr = sameInstances (crate2nix.builtRustCratesForRoots {
      inherit crateConfigs;
      runTests = false;
      buildRustCrateForPkgsFunc = instancesFunc;
      packageIds = roots;
      features = [ "default" ];
    });
    expected = { common = true; leaf = true; };
  };

  # ... while per-root memoization instantiates them per root.
  testPerRootDoesNotShareInstances = {
    expr = sameInstances (lib.genAttrs roots (packageId:
      (crate2nix.builtRustCratesWithFeatures {
        inherit packageId crateConfigs;
        buildRustCrateForPkgsFunc = instancesFunc;
        runTests = false;
        features = [ "default" ];
      }).crates.${packageId}));
    expected = { common = false; leaf = false; };
  };

  testSameAsPerRoot = {
    expr = shared false;
    expected = perRootAll false;
  };

  testSameAsPerRootWithTests = {
    expr = shared true;
    expected = perRootAll true;
  };

  # A dev-dependency that depends back on the tested root gets the root
  # without its dev-dependencies, as with cargo, and as
  # `builtRustCratesWithFeatures` does.
  testDevDependencyCycle =
    let
      cyclicConfigs = crateConfigs // {
        pkg_dev_dep = crateConfigs.pkg_dev_dep // {
          dependencies = [{ name = "root_a"; packageId = "pkg_root_a"; }];
        };
      };
      roots = crate2nix.builtRustCratesForRoots {
        inherit buildRustCrateForPkgsFunc;
        crateConfigs = cyclicConfigs;
        packageIds = [ "pkg_root_a" ];
        features = [ "default" ];
        runTests = true;
      };
      perRoot = (crate2nix.builtRustCratesWithFeatures {
        inherit buildRustCrateForPkgsFunc;
        crateConfigs = cyclicConfigs;
        packageId = "pkg_root_a";
        features = [ "default" ];
        runTests = true;
      }).crates.pkg_root_a;
      rootBelowDevDep = root: dependencyNamed "root_a" (dependencyNamed "dev_dep" root);
    in
    {
      expr = {
        sameAsPerRoot = roots.pkg_root_a == perRoot;
        rootBelowDevDep = map (d: d.crateName) (rootBelowDevDep roots.pkg_root_a).dependencies;
      };
      expected = {
        sameAsPerRoot = true;
        rootBelowDevDep = [ "common" "lib_b" ];
      };
    };

  testDevDependenciesOnlyWithTests = {
    expr = map (d: d.crateName) (shared true).pkg_root_a.dependencies;
    expected = [ "common" "lib_b" "dev_dep" ];
  };

  # `common` is reached with different features from different roots and
  # must not be shared between them.
  testFeatureVariantsStayDistinct = {
    expr = lib.mapAttrs (_: commonFeatures) (shared false);
    expected = {
      pkg_root_a = [ [ "default" ] ];
      pkg_root_b = [ [ "default" "extra" ] ];
      pkg_root_c = [ [ "default" ] ];
    };
  };

  testSameAsPerMemberPackageUnification = {
    expr = sharedIn "package" false;
    expected = perMemberIn "package" false;
  };

  testSameAsPerMemberWorkspaceUnification = {
    expr = sharedIn "workspace" false;
    expected = perMemberIn "workspace" false;
  };

  testSameAsPerMemberWorkspaceUnificationWithTests = {
    expr = sharedIn "workspace" true;
    expected = perMemberIn "workspace" true;
  };

  # With workspace unification, `common` gets the union of the features all
  # members enable, in every member.
  testWorkspaceUnificationUnifiesFeatures = {
    expr = lib.mapAttrs (_: commonFeatures) (sharedIn "workspace" false);
    expected = {
      pkg_root_a = [ [ "default" "extra" ] ];
      pkg_root_b = [ [ "default" "extra" ] ];
      pkg_root_c = [ [ "default" "extra" ] ];
    };
  };

  # Explicit features for a member that differ from `rootFeatures` resolve
  # the workspace again, as `builtRustCratesWithFeatures` does.
  testWorkspaceUnificationOtherFeatures = {
    expr = (crate2nixFor "workspace").builtRustCratesForRoots {
      inherit buildRustCrateForPkgsFunc;
      packageIds = [ "pkg_root_c" ];
      features = [ ];
      runTests = false;
    };
    expected = {
      pkg_root_c = ((crate2nixFor "workspace").builtRustCratesWithFeatures {
        inherit buildRustCrateForPkgsFunc;
        packageId = "pkg_root_c";
        features = [ ];
        runTests = false;
      }).crates.pkg_root_c;
    };
  };

  testSingleRoot = {
    expr = crate2nix.builtRustCratesForRoots {
      inherit crateConfigs buildRustCrateForPkgsFunc;
      packageIds = [ "pkg_root_b" ];
      features = [ "default" ];
      runTests = false;
    };
    expected = { pkg_root_b = perRoot false "pkg_root_b"; };
  };

  # Cargo.nix leaves out `libName` if it is the crate name with `-` replaced
  # by `_`: `buildRustCrate` still gets it, so that the derivations are the
  # same as with `libName` in Cargo.nix.
  testLibNameDefaultsToCrateNameWithUnderscores = {
    expr = lib.mapAttrs (_: crate: crate.libName)
      (crate2nix.builtRustCratesWithFeatures {
        crateConfigs = {
          "pkg_app" = crate "my-app" {
            dependencies = [
              { name = "dashed-dep"; packageId = "pkg_dashed"; }
              { name = "custom-dep"; packageId = "pkg_custom"; }
              { name = "plain"; packageId = "pkg_plain"; }
            ];
          };
          "pkg_dashed" = crate "dashed-dep" { };
          "pkg_custom" = crate "custom-dep" { libName = "custom_lib"; };
          "pkg_plain" = crate "plain" { };
        };
        inherit buildRustCrateForPkgsFunc;
        packageId = "pkg_app";
        features = [ "default" ];
        runTests = false;
      }).crates;
    expected = {
      pkg_app = "my_app";
      pkg_dashed = "dashed_dep";
      pkg_custom = "custom_lib";
      pkg_plain = "plain";
    };
  };
}
