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
      "pkg_numtest" = [ "default" ];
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
      "pkg_root" = [ "default" ];
      "pkg_id1" = [ "default" ];
      "pkg_id3" = [ ];
    };
  };

  testRootPackageWithOptional = {
    expr = packageFeatures "pkg_root" [ "default" "optional_id2" ];
    expected = {
      "pkg_root" = [ "default" "optional_id2" ];
      "pkg_id1" = [ "default" ];
      "pkg_id2" = [ "default" ];
      "pkg_id3" = [ ];
    };
  };

  # Resolving pkg_http again for tls_lib_b's `json` must not turn on its
  # feature `rustls` (and with it rustls' `aws-lc-rs`).
  testDepSyntaxAddsNoImplicitFeature = {
    expr = packageFeatures "pkg_tls_app" [ "default" ];
    expected = {
      "pkg_tls_app" = [ "default" ];
      "pkg_tls_lib_a" = [ "default" ];
      "pkg_tls_lib_b" = [ "default" ];
      "pkg_http" = [ "__rustls" "default" "dep:rustls" "json" "rustls-no-provider" ];
      "pkg_rustls" = [ ];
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
      "pkg_proc_macro" = [ "default" ];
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
        "pkg_proc_macro" = [ "default" ];
        "pkg_id1" = [ "default" "for_proc_macro" ];
      };
    };
  };
}
