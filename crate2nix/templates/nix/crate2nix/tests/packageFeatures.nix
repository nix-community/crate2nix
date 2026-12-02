{ lib, crate2nix, stdenv }:
let
  crateConfigs = {
    "pkg_root" = {
      crateName = "id1";
      features = {
        "optional_id2" = [ ];
      };
      dependencies = [
        {
          name = "id1";
          packageId = "pkg_id1";
        }
        {
          name = "optional_id2";
          packageId = "pkg_id2";
          optional = true;
        }
        {
          name = "id3";
          packageId = "pkg_id3";
          usesDefaultFeatures = false;
        }
      ];
    };
    "pkg_with_feature_clash" = {
      dependencies = [
        {
          name = "id1";
          packageId = "pkg_id1";
        }
      ];
      buildDependencies = [
        {
          name = "id1";
          packageId = "pkg_id1";
          features = [ "for_build" ];
        }
      ];
    };
    "pkg_id1" = {
      crateName = "id1";
      features = {
        "default" = [ ];
      };
    };
    "pkg_with_proc_macro" = {
      crateName = "with_proc_macro";
      dependencies = [
        {
          name = "id1";
          packageId = "pkg_id1";
        }
        {
          name = "proc_macro";
          packageId = "pkg_proc_macro";
        }
      ];
    };
    "pkg_proc_macro" = {
      crateName = "proc_macro";
      procMacro = true;
      dependencies = [
        {
          name = "id1";
          packageId = "pkg_id1";
          features = [ "for_proc_macro" ];
        }
      ];
    };
    "pkg_id2" = {
      crateName = "id2";
      features = { };
    };
    "pkg_id3" = {
      crateName = "id3";
      features = { };
    };

    # Declares an empty `default = []`, like document-features, which checks
    # `cfg(feature = "default")`.
    "pkg_empty_default" = {
      crateName = "empty_default";
      features = {
        "default" = [ ];
      };
    };
    "pkg_default_edges" = {
      crateName = "default_edges";
      dependencies = [
        # Default features on, but pkg_id3 declares no `default` feature.
        {
          name = "id3";
          packageId = "pkg_id3";
        }
        {
          name = "empty_default";
          packageId = "pkg_empty_default";
        }
      ];
    };
    "pkg_no_default_edges" = {
      crateName = "no_default_edges";
      dependencies = [
        {
          name = "id3";
          packageId = "pkg_id3";
          usesDefaultFeatures = false;
        }
        {
          name = "empty_default";
          packageId = "pkg_empty_default";
          usesDefaultFeatures = false;
        }
      ];
    };

    "pkg_numtest" = {
      crateName = "numtest";
      dependencies = [
        {
          name = "num";
          packageId = "pkg_num";
        }
      ];
    };

    "pkg_num_bigint" = {
      crateName = "num-bigint";
    };

    "pkg_num" = {
      crateName = "num";
      dependencies = [
        {
          name = "num-bigint";
          packageId = "pkg_num_bigint";
          usesDefaultFeatures = false;
          optional = true;
        }
      ];
      features = {
        "default" = [ "std" ];
        "std" = [ "num-bigint/std" ];
      };
    };

    # Shaped like reqwest 0.13: `rustls` is a feature of its own that enables
    # more than the optional dependency `rustls`, which `__rustls` enables as
    # `dep:rustls`.
    "pkg_tls_app" = {
      crateName = "tls_app";
      dependencies = [
        {
          name = "tls_lib_a";
          packageId = "pkg_tls_lib_a";
        }
        {
          name = "tls_lib_b";
          packageId = "pkg_tls_lib_b";
        }
      ];
    };
    "pkg_tls_lib_a" = {
      crateName = "tls_lib_a";
      dependencies = [
        {
          name = "http";
          packageId = "pkg_http";
          features = [ "rustls-no-provider" ];
        }
      ];
    };
    "pkg_tls_lib_b" = {
      crateName = "tls_lib_b";
      dependencies = [
        {
          name = "http";
          packageId = "pkg_http";
          features = [ "json" ];
        }
      ];
    };
    "pkg_http" = {
      crateName = "http";
      dependencies = [
        {
          name = "rustls";
          packageId = "pkg_rustls";
          optional = true;
          usesDefaultFeatures = false;
        }
      ];
      features = {
        "__rustls" = [ "dep:rustls" ];
        "json" = [ ];
        "rustls" = [ "__rustls" "rustls/aws-lc-rs" ];
        "rustls-no-provider" = [ "__rustls" ];
      };
    };
    "pkg_rustls" = {
      crateName = "rustls";
      features = {
        "aws-lc-rs" = [ ];
      };
    };
  };
  packageFeatures =
    packageId: features:
    crate2nix.mergePackageFeatures
      {
        target = crate2nix.makeDefaultTarget stdenv.hostPlatform;
        runTests = false;
        rootPackageId = packageId;
        inherit crateConfigs packageId features;
      };
  packageFeaturesByKind =
    packageId: features:
    crate2nix.mergePackageFeaturesByKind
      {
        target = crate2nix.makeDefaultTarget stdenv.hostPlatform;
        splitHost = true;
        runTests = false;
        rootPackageId = packageId;
        inherit crateConfigs packageId features;
      };
in
{

  testNumDependencies = {
    expr = packageFeatures "pkg_num" [ "default" ];
    expected = {
      "pkg_num" = [ "default" "num-bigint" "num-bigint/std" "std" ];
      "pkg_num_bigint" = [ "std" ];
    };
  };

  testNumTestDependencies = {
    expr = packageFeatures "pkg_numtest" [ "default" ];
    expected = {
      "pkg_numtest" = [ ];
      "pkg_num" = [ "default" "num-bigint" "num-bigint/std" "std" ];
      "pkg_num_bigint" = [ "std" ];
    };
  };

  testTerminalPackageDependency = {
    expr = packageFeatures "pkg_id1" [ ];
    expected = {
      "pkg_id1" = [ ];
    };
  };

  testTerminalPackageDependencyWithDefault = {
    expr = packageFeatures "pkg_id1" [ "default" ];
    expected = {
      "pkg_id1" = [ "default" ];
    };
  };

  testRootPackage = {
    expr = packageFeatures "pkg_root" [ "default" ];
    expected = {
      # pkg_root declares no `default` feature.
      "pkg_root" = [ ];
      "pkg_id1" = [ "default" ];
      "pkg_id3" = [ ];
    };
  };

  testRootPackageWithOptional = {
    expr = packageFeatures "pkg_root" [ "default" "optional_id2" ];
    expected = {
      "pkg_root" = [ "optional_id2" ];
      "pkg_id1" = [ "default" ];
      "pkg_id2" = [ ];
      "pkg_id3" = [ ];
    };
  };

  # Resolving pkg_http again for tls_lib_b's `json` must not turn on its
  # feature `rustls` (and with it rustls' `aws-lc-rs`).
  testDepSyntaxAddsNoImplicitFeature = {
    expr = packageFeatures "pkg_tls_app" [ "default" ];
    expected = {
      "pkg_tls_app" = [ ];
      "pkg_tls_lib_a" = [ ];
      "pkg_tls_lib_b" = [ ];
      "pkg_http" = [ "__rustls" "dep:rustls" "json" "rustls-no-provider" ];
      "pkg_rustls" = [ ];
    };
  };

  # Like cargo, "default" is only enabled for crates that declare it, so
  # that a crate without it is built the same whether it is reached with
  # default features or without (#485).
  testDefaultOnlyIfDeclared = {
    expr = packageFeatures "pkg_default_edges" [ "default" ];
    expected = {
      "pkg_default_edges" = [ ];
      "pkg_id3" = [ ];
      "pkg_empty_default" = [ "default" ];
    };
  };

  # An empty `default = []` is not enabled when nothing requests it, as in
  # cargo.
  testEmptyDefaultNotRequested = {
    expr = packageFeatures "pkg_no_default_edges" [ "default" ];
    expected = {
      "pkg_no_default_edges" = [ ];
      "pkg_id3" = [ ];
      "pkg_empty_default" = [ ];
    };
  };

  # A dependency resolved before with the same features is not resolved
  # again, even if the edge requests a "default" that the dependency does not
  # declare. Otherwise, crates are resolved again for every path to them.
  # The dependencies are in the cache already and their `dependencies`
  # throw if they are resolved again.
  testCacheHitForUndeclaredDefault = {
    expr = crate2nix.mergePackageFeatures {
      target = crate2nix.makeDefaultTarget stdenv.hostPlatform;
      packageId = "cached_root";
      features = [ ];
      featuresByPackageId = {
        target = {
          cached_no_default = crate2nix.listToSet [ ];
          cached_empty_default = crate2nix.listToSet [ "default" ];
        };
        host = { };
      };
      crateConfigs = {
        "cached_root" = {
          crateName = "cached_root";
          dependencies = [
            {
              name = "cached_no_default";
              packageId = "cached_no_default";
            }
            {
              name = "cached_empty_default";
              packageId = "cached_empty_default";
            }
          ];
        };
        "cached_no_default" = {
          crateName = "cached_no_default";
          dependencies = throw "cached_no_default was resolved again";
        };
        "cached_empty_default" = {
          crateName = "cached_empty_default";
          features = {
            "default" = [ ];
          };
          dependencies = throw "cached_empty_default was resolved again";
        };
      };
    };
    expected = {
      "cached_root" = [ ];
      "cached_no_default" = [ ];
      "cached_empty_default" = [ "default" ];
    };
  };

  testPackageWithFeatureClash = {
    expr = packageFeatures "pkg_with_feature_clash" [ ];
    expected = {
      "pkg_with_feature_clash" = [ ];
      "pkg_id1" = [ "default" "for_build" ];
    };
  };

  testPackageWithFeatureClashSplitHost = {
    expr = packageFeaturesByKind "pkg_with_feature_clash" [ ];
    expected = {
      target = {
        "pkg_with_feature_clash" = [ ];
        "pkg_id1" = [ "default" ];
      };
      host = {
        "pkg_id1" = [ "default" "for_build" ];
      };
    };
  };

  testProcMacroDependencyUnified = {
    expr = packageFeatures "pkg_with_proc_macro" [ ];
    expected = {
      "pkg_with_proc_macro" = [ ];
      "pkg_proc_macro" = [ ];
      "pkg_id1" = [ "default" "for_proc_macro" ];
    };
  };

  testProcMacroDependencySplitHost = {
    expr = packageFeaturesByKind "pkg_with_proc_macro" [ ];
    expected = {
      target = {
        "pkg_with_proc_macro" = [ ];
        "pkg_id1" = [ "default" ];
      };
      host = {
        "pkg_proc_macro" = [ ];
        "pkg_id1" = [ "default" "for_proc_macro" ];
      };
    };
  };
}
