{ lib, crate2nix, stdenv }:
let
  crateConfigs = {
    "pkg_root" = {
      crateName = "root";
      dependencies = [
        {
          name = "same";
          packageId = "pkg_same";
          features = [ "a" ];
        }
        {
          name = "different";
          packageId = "pkg_different";
        }
        {
          name = "unused_by_crate2nix";
          packageId = "pkg_unused_by_crate2nix";
          target = { ... }: false;
        }
      ];
    };
    "pkg_same" = {
      crateName = "same";
      dependencies = [
        {
          name = "optional";
          packageId = "pkg_optional";
          optional = true;
        }
      ];
      features = {
        "a" = [ "dep:optional" "optional/x" ];
      };
      # crate2nix's `dep:optional` and `optional/x` are not compared.
      resolvedDefaultFeatures = [ "a" ];
    };
    "pkg_optional" = {
      crateName = "optional";
      features = {
        "x" = [ ];
      };
      resolvedDefaultFeatures = [ "x" ];
    };
    "pkg_different" = {
      crateName = "different";
      features = {
        "default" = [ ];
        "b" = [ ];
      };
      resolvedDefaultFeatures = [ "b" "default" ];
    };
    # Not built for this target, e.g. a Windows-only dependency.
    "pkg_unused_by_crate2nix" = {
      crateName = "unused_by_crate2nix";
    };
  };
  diff =
    args: builtins.fromJSON (crate2nix.diffDefaultPackageFeatures ({
      target = crate2nix.makeDefaultTarget stdenv.hostPlatform;
      inherit crateConfigs;
      features = [ "default" ];
    } // args));
in
{
  testDiff = {
    expr = diff { packageId = "pkg_root"; };
    expected = {
      onlyInCargo = [ "pkg_unused_by_crate2nix" ];
      onlyInCrate2Nix = [ ];
      differentFeatures = {
        "pkg_different" = {
          cargo = [ "b" "default" ];
          crate2nix = [ "default" ];
        };
      };
    };
  };

}
