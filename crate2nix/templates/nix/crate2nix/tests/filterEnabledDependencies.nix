{ lib, pkgs, crate2nix, stdenv }:
let
  target = crate2nix.makeDefaultTarget stdenv.hostPlatform;
  optionalDep = {
    name = "dep";
    packageId = "pkg_dep";
    optional = true;
  };
  renamedDep = {
    name = "dep";
    rename = "dep2";
    packageId = "pkg_dep2";
    optional = true;
  };
  enabledIds = args:
    map (d: d.packageId) (crate2nix.filterEnabledDependencies ({ inherit target; } // args));

  # A crate with a feature `dep` of its own: the optional dependency `dep` is
  # only enabled by `with_dep`, as `dep:dep`.
  crateConfigs = {
    "root" = {
      crateName = "root";
      dependencies = [ optionalDep ];
      features = {
        "default" = [ ];
        "dep" = [ "flag" ];
        "flag" = [ ];
        "with_dep" = [ "dep:dep" ];
        # Like rustls' `aws_lc_rs`: `dep/std` also enables the feature `dep`.
        "with_dep_std" = [ "dep:dep" "dep/std" ];
      };
    };
    "pkg_dep" = {
      crateName = "dep";
    };
  };
  # Like crateConfigs, with the optional dependency as a build dependency.
  buildDepCrateConfigs = crateConfigs // {
    "root" = builtins.removeAttrs crateConfigs.root [ "dependencies" ] // {
      buildDependencies = [ optionalDep ];
    };
  };
  builtWith = { crates ? crateConfigs, featureUnification ? "package", attr ? "dependencies" }: features:
    map (d: d.crateName)
      ((pkgs.callPackage ../default.nix {
        inherit crates featureUnification;
        rootFeatures = features;
        workspaceMemberIds = [ "root" ];
      }).builtRustCratesWithFeatures {
        packageId = "root";
        inherit features;
        runTests = false;
        buildRustCrateForPkgsFunc = _: lib.id;
      }).crates.root.${attr};
  builtDependencies = builtWith { };
in
{
  testNonOptionalDependency = {
    expr = enabledIds {
      dependencies = [ (builtins.removeAttrs optionalDep [ "optional" ]) ];
      features = [ ];
    };
    expected = [ "pkg_dep" ];
  };

  testOptionalDependencyDisabled = {
    expr = enabledIds { dependencies = [ optionalDep ]; features = [ "other" ]; };
    expected = [ ];
  };

  # Without a feature map (as before), a same-named feature enables it.
  testImplicitFeatureWithoutFeatureMap = {
    expr = enabledIds { dependencies = [ optionalDep ]; features = [ "dep" ]; };
    expected = [ "pkg_dep" ];
  };

  testImplicitFeatureInFeatureMap = {
    expr = enabledIds {
      dependencies = [ optionalDep ];
      featureMap = { dep = [ "dep:dep" ]; };
      features = [ "dep" "dep:dep" ];
    };
    expected = [ "pkg_dep" ];
  };

  testDepSyntax = {
    expr = enabledIds {
      dependencies = [ optionalDep ];
      featureMap = { with_dep = [ "dep:dep" ]; };
      features = [ "dep:dep" "with_dep" ];
    };
    expected = [ "pkg_dep" ];
  };

  testDependencyFeature = {
    expr = enabledIds {
      dependencies = [ optionalDep ];
      featureMap = { with_dep = [ "dep:dep" ]; std = [ "dep/std" ]; };
      features = [ "dep/std" "std" ];
    };
    expected = [ "pkg_dep" ];
  };

  testWeakDependencyFeature = {
    expr = enabledIds {
      dependencies = [ optionalDep ];
      featureMap = { with_dep = [ "dep:dep" ]; std = [ "dep?/std" ]; };
      features = [ "dep?/std" "std" ];
    };
    expected = [ ];
  };

  # Cargo defines no implicit feature `dep` here: the crate's own feature
  # `dep` does not enable the dependency.
  testOwnSameNamedFeature = {
    expr = enabledIds {
      dependencies = [ optionalDep ];
      featureMap = crateConfigs.root.features;
      features = [ "dep" "flag" ];
    };
    expected = [ ];
  };

  testOwnSameNamedFeatureRenamed = {
    expr = enabledIds {
      dependencies = [ renamedDep ];
      featureMap = { dep2 = [ ]; with_dep = [ "dep:dep2" ]; };
      features = [ "dep2" ];
    };
    expected = [ ];
  };

  testOwnSameNamedFeatureResolved = {
    expr = crate2nix.mergePackageFeatures {
      inherit crateConfigs target;
      packageId = "root";
      features = [ "dep" ];
    };
    expected = {
      "root" = [ "dep" "flag" ];
    };
  };

  testDepSyntaxResolved = {
    expr = crate2nix.mergePackageFeatures {
      inherit crateConfigs target;
      packageId = "root";
      features = [ "with_dep" ];
    };
    expected = {
      "root" = [ "dep:dep" "with_dep" ];
      "pkg_dep" = [ "default" ];
    };
  };

  testDependencyFeatureEnablesSameNamedFeatureResolved = {
    expr = crate2nix.mergePackageFeatures {
      inherit crateConfigs target;
      packageId = "root";
      features = [ "with_dep_std" ];
    };
    expected = {
      "root" = [ "dep" "dep/std" "dep:dep" "flag" "with_dep_std" ];
      "pkg_dep" = [ "default" "std" ];
    };
  };

  testOwnSameNamedFeatureBuild = {
    expr = builtDependencies [ "dep" ];
    expected = [ ];
  };

  testDepSyntaxBuild = {
    expr = builtDependencies [ "with_dep" ];
    expected = [ "dep" ];
  };

  testOwnSameNamedFeatureBuildWorkspace = {
    expr = builtWith { featureUnification = "workspace"; } [ "dep" ];
    expected = [ ];
  };

  testDepSyntaxBuildWorkspace = {
    expr = builtWith { featureUnification = "workspace"; } [ "with_dep" ];
    expected = [ "dep" ];
  };

  testOwnSameNamedFeatureBuildDependencies = {
    expr = builtWith { crates = buildDepCrateConfigs; attr = "buildDependencies"; } [ "dep" ];
    expected = [ ];
  };

  testDepSyntaxBuildDependencies = {
    expr = builtWith { crates = buildDepCrateConfigs; attr = "buildDependencies"; } [ "with_dep" ];
    expected = [ "dep" ];
  };

  # `dep/std` on an optional build dependency also enables the feature `dep`.
  testDependencyFeatureEnablesSameNamedFeatureBuildDependencies = {
    expr = crate2nix.mergePackageFeatures {
      crateConfigs = buildDepCrateConfigs;
      inherit target;
      packageId = "root";
      features = [ "with_dep_std" ];
    };
    expected = {
      "root" = [ "dep" "dep/std" "dep:dep" "flag" "with_dep_std" ];
      "pkg_dep" = [ "default" "std" ];
    };
  };

  # An own feature `dep` that names no `dep:dep` does not enable the dependency.
  testOwnSameNamedFeatureWithoutDepSyntax = {
    expr = enabledIds {
      dependencies = [ optionalDep ];
      featureMap = { dep = [ "flag" ]; flag = [ ]; std = [ "dep/std" ]; };
      features = [ "dep" "flag" ];
    };
    expected = [ ];
  };

  # An own feature `dep` that does name `dep:dep` enables it, by expanding to it.
  testOwnSameNamedFeatureWithDepSyntax = {
    expr = enabledIds {
      dependencies = [ optionalDep ];
      featureMap = { dep = [ "dep:dep" "flag" ]; flag = [ ]; };
      features = [ "dep" "dep:dep" "flag" ];
    };
    expected = [ "pkg_dep" ];
  };

  # Like icu's `serde = [ "dep:serde" "tinystr/serde" ]`: `serde/derive`
  # enables the feature `serde`, which Cargo expands.
  testDependencyFeatureEnablesExplicitSameNamedFeature = {
    expr = crate2nix.mergePackageFeatures {
      inherit target;
      packageId = "root";
      features = [ "derive" ];
      crateConfigs = {
        "root" = {
          crateName = "root";
          dependencies = [
            { name = "serde"; packageId = "serde"; optional = true; }
            { name = "tinystr"; packageId = "tinystr"; }
          ];
          features = {
            "derive" = [ "serde/derive" ];
            "serde" = [ "dep:serde" "tinystr/serde" ];
          };
        };
        "serde" = { crateName = "serde"; features = { "derive" = [ ]; }; };
        "tinystr" = { crateName = "tinystr"; features = { "serde" = [ ]; }; };
      };
    };
    expected = {
      "root" = [ "dep:serde" "derive" "serde" "serde/derive" "tinystr/serde" ];
      "serde" = [ "default" "derive" ];
      "tinystr" = [ "default" "serde" ];
    };
  };
}
