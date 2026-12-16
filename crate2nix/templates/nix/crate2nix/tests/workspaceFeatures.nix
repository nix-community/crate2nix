{ lib, pkgs, crate2nix, stdenv }:
let
  # Two workspace members enable different features of a shared dependency.
  # member_a also enables "dev" through a dev-dependency.
  crateConfigs = {
    "member_a" = {
      crateName = "member_a";
      dependencies = [
        {
          name = "shared";
          packageId = "shared";
          features = [ "a" ];
        }
      ];
      devDependencies = [
        {
          name = "shared";
          packageId = "shared";
          features = [ "dev" ];
        }
      ];
    };
    "member_b" = {
      crateName = "member_b";
      dependencies = [
        {
          name = "shared";
          packageId = "shared";
          features = [ "b" ];
        }
      ];
    };
    "not_a_member" = {
      crateName = "not_a_member";
      dependencies = [
        {
          name = "shared";
          packageId = "shared";
          usesDefaultFeatures = false;
          features = [ "c" ];
        }
      ];
    };
    "shared" = {
      crateName = "shared";
      dependencies = [
        {
          name = "leaf";
          packageId = "leaf";
          optional = true;
        }
      ];
      # Dev-dependencies of crates other than workspace members never count,
      # also not in test builds.
      devDependencies = [
        {
          name = "shared_dev_only";
          packageId = "shared_dev_only";
        }
        {
          name = "leaf";
          packageId = "leaf";
          features = [ "from_shared_dev" ];
        }
      ];
      features = {
        "default" = [ ];
        "a" = [ ];
        # Enables the optional dependency and a feature of it.
        "b" = [ "leaf/from_b" ];
        "c" = [ ];
        "dev" = [ ];
      };
    };
    "leaf" = {
      crateName = "leaf";
      features = {
        "from_b" = [ ];
        "from_shared_dev" = [ ];
      };
    };
    "shared_dev_only" = {
      crateName = "shared_dev_only";
    };
  };
  memberIds = [ "member_a" "member_b" ];
  target = runTests: crate2nix.makeDefaultTarget stdenv.hostPlatform // { test = runTests; };

  packageFeatures = packageId: runTests:
    crate2nix.mergePackageFeatures {
      target = target runTests;
      features = [ "default" ];
      inherit crateConfigs packageId runTests;
    };
  # The template functions as included in a Cargo.nix with these crates.
  crate2nixFor = featureUnification: pkgs.callPackage ./cargoNixInternal.nix {
    crates = crateConfigs;
    rootFeatures = [ "default" ];
    workspaceMemberIds = memberIds;
    inherit featureUnification;
  };
  workspaceFeatures = args:
    (crate2nixFor "workspace").mergeWorkspaceFeatures ({
      target = target (args.runTests or false);
    } // args);
  # The crate configs that would be passed to buildRustCrate.
  builtCrates = featureUnification: packageId: runTests:
    ((crate2nixFor featureUnification).builtRustCratesWithFeatures {
      inherit packageId runTests;
      features = [ "default" ];
      buildRustCrateForPkgsFunc = _: lib.id;
    }).crates;
  featuresOf = crate: crate.features;

  expectedBuild = {
    "member_a" = [ ];
    "member_b" = [ ];
    "shared" = [ "a" "b" "default" "leaf" "leaf/from_b" ];
    "leaf" = [ "from_b" ];
  };
in
{
  # Today's behaviour, which featureUnification = "package" keeps: each
  # member resolves the shared dependency's features on its own.
  testPackageMemberA = {
    expr = packageFeatures "member_a" false;
    expected = {
      "member_a" = [ ];
      "shared" = [ "a" "default" ];
    };
  };

  testPackageMemberB = {
    expr = packageFeatures "member_b" false;
    expected = {
      "member_b" = [ ];
      "shared" = [ "b" "default" "leaf" "leaf/from_b" ];
      "leaf" = [ "from_b" ];
    };
  };

  testPackageMemberATests = {
    expr = packageFeatures "member_a" true;
    expected = {
      "member_a" = [ ];
      "shared" = [ "a" "default" "dev" ];
    };
  };

  # Normal builds unify the members' features, without dev-dependencies.
  testWorkspace = {
    expr = workspaceFeatures { };
    expected = expectedBuild;
  };

  testWorkspaceForMember = {
    expr = workspaceFeatures { packageId = "member_b"; };
    expected = expectedBuild;
  };

  # Test builds also unify the features of all members' dev-dependencies.
  testWorkspaceTests = {
    expr = workspaceFeatures { packageId = "member_b"; runTests = true; };
    expected = expectedBuild // {
      "shared" = [ "a" "b" "default" "dev" "leaf" "leaf/from_b" ];
    };
  };

  # The dev-dependencies of a crate that is not a workspace member stay out
  # of test builds, in both modes.
  testNonMemberDevDependencies = {
    expr = map (features: features ? shared_dev_only || builtins.elem "from_shared_dev" (features.leaf or [ ])) [
      (packageFeatures "member_a" true)
      (packageFeatures "member_b" true)
      (workspaceFeatures { runTests = true; })
      (workspaceFeatures { packageId = "not_a_member"; runTests = true; })
    ];
    expected = [ false false false false ];
  };

  # Features given for one package apply to it; the other members keep
  # rootFeatures.
  testWorkspaceOverriddenFeatures = {
    expr = workspaceFeatures { packageId = "member_a"; features = [ "x" ]; };
    expected = expectedBuild // {
      "member_a" = [ "x" ];
    };
  };

  # A package that is not a workspace member is resolved with the members.
  testWorkspaceNonMember = {
    expr = workspaceFeatures { packageId = "not_a_member"; };
    expected = expectedBuild // {
      "not_a_member" = [ ];
      "shared" = [ "a" "b" "c" "default" "leaf" "leaf/from_b" ];
    };
  };

  # A member's own features and those that another member enables for it can
  # enable a feature of a dependency only together (`dep?/std`). The order of
  # the members makes no difference, also not for a proc-macro, whose
  # dependencies are resolved for the build platform, and in test builds.
  testWorkspaceWeakDependencyFeature =
    let
      configs = procMacro: {
        app = {
          crateName = "app";
          dependencies = [
            {
              name = "library";
              packageId = "library";
              usesDefaultFeatures = false;
              features = [ "extra" ];
            }
          ];
        };
        library = {
          crateName = "library";
          inherit procMacro;
          dependencies = [
            {
              name = "dep";
              packageId = "dep";
              optional = true;
            }
          ];
          features = {
            "default" = [ "std" ];
            "std" = [ "dep?/std" ];
            "extra" = [ "dep:dep" ];
          };
        };
        dep = {
          crateName = "dep";
          features = { "std" = [ ]; };
        };
      };
      resolve = { procMacro, splitHost, runTests, memberIds }:
        let
          features = (crate2nixFor "workspace").mergeWorkspaceFeaturesByKind {
            crateConfigs = configs procMacro;
            target = target runTests;
            inherit memberIds splitHost runTests;
          };
          ofKind = features.${if procMacro && splitHost then "host" else "target"};
        in
        {
          library = lib.intersectLists [ "default" "extra" "std" ] ofKind.library;
          inherit (ofKind) dep;
        };
    in
    {
      expr = lib.unique (map resolve (lib.cartesianProduct {
        procMacro = [ false true ];
        splitHost = [ false true ];
        runTests = [ false true ];
        memberIds = [ [ "app" "library" ] [ "library" "app" ] ];
      }));
      expected = [{ library = [ "default" "extra" "std" ]; dep = [ "std" ]; }];
    };

  # A feature that another member enables can also be one of a
  # dev-dependency, for the test builds, in any order of the members.
  testWorkspaceDevDependencyFeature =
    let
      crateConfigs = {
        app = {
          crateName = "app";
          dependencies = [
            {
              name = "library";
              packageId = "library";
              features = [ "extra" ];
            }
          ];
        };
        library = {
          crateName = "library";
          devDependencies = [
            {
              name = "testing";
              packageId = "testing";
            }
          ];
          features = { "extra" = [ "testing/x" ]; };
        };
        testing = {
          crateName = "testing";
          features = { "x" = [ ]; };
        };
      };
      resolve = runTests: memberIds:
        ((crate2nixFor "workspace").mergeWorkspaceFeatures {
          target = target runTests;
          inherit crateConfigs memberIds runTests;
        }).testing or null;
      orders = [ [ "app" "library" ] [ "library" "app" ] ];
    in
    {
      expr = map (resolve true) orders ++ map (resolve false) orders;
      expected = [ [ "x" ] [ "x" ] null null ];
    };

  testBuiltPackageDiffers = {
    expr = map featuresOf [
      (builtCrates "package" "member_a" false).shared
      (builtCrates "package" "member_b" false).shared
    ];
    expected = [
      [ "a" "default" ]
      [ "b" "default" "leaf" "leaf/from_b" ]
    ];
  };

  testBuiltWorkspaceShared = {
    expr = map featuresOf [
      (builtCrates "workspace" "member_a" false).shared
      (builtCrates "workspace" "member_b" false).shared
      (builtCrates "workspace" "member_a" true).shared
      (builtCrates "workspace" "member_b" true).shared
    ];
    expected = [
      [ "a" "b" "default" "leaf" "leaf/from_b" ]
      [ "a" "b" "default" "leaf" "leaf/from_b" ]
      [ "a" "b" "default" "dev" "leaf" "leaf/from_b" ]
      [ "a" "b" "default" "dev" "leaf" "leaf/from_b" ]
    ];
  };

  # Only the tested package itself gets its dev-dependencies wired.
  testBuiltWorkspaceDevDependencies = {
    expr = map (crate: builtins.length crate.dependencies) [
      (builtCrates "workspace" "member_a" false).member_a
      (builtCrates "workspace" "member_a" true).member_a
      (builtCrates "workspace" "member_b" true).member_a
    ];
    expected = [ 1 2 1 ];
  };

  testInvalidFeatureUnification = {
    expr = (builtins.tryEval (builtCrates "selected" "member_a" false)).success;
    expected = false;
  };
}
