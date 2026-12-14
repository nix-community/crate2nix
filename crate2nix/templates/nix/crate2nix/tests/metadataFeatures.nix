# featureUnification = "metadata": `metadataMergedFeatures` and
# `checkMetadataFeatures`.
{ pkgs, lib, crate2nix }:
let
  crateConfigs = {
    app = {
      features = {
        default = [ "strong" ];
        strong = [ "lf/g" ];
        weak = [ "lf?/f" ];
        uses_other = [ "dep:other" ];
      };
      # As cargo metadata reports them: feature names only.
      resolvedDefaultFeatures = [ "default" "strong" "weak" ];
    };
    leaf = { };
  };
  metadataLib = cargoMetadataFeatureOptions: pkgs.callPackage ./cargoNixInternal.nix {
    featureUnification = "metadata";
    inherit cargoMetadataFeatureOptions;
  };
  throws = value: !(builtins.tryEval (builtins.deepSeq value value)).success;
in
{
  # Expanded through the feature map, so that `lf/g` enables the optional
  # dependency `lf`; `uses_other` isn't enabled, so neither is `dep:other`.
  testExpandsResolvedFeatures = {
    expr = (crate2nix.metadataMergedFeatures crateConfigs).target;
    expected = {
      app = [ "default" "lf/g" "lf?/f" "strong" "weak" ];
      leaf = [ ];
    };
  };

  testHostIsTarget = {
    expr =
      let
        merged = crate2nix.metadataMergedFeatures crateConfigs;
      in
      merged.host == merged.target;
    expected = true;
  };

  testDefaultFeaturesAccepted = {
    expr = (metadataLib [ "--all-features" ]).checkMetadataFeatures [ "default" ] "ok";
    expected = "ok";
  };

  testOtherFeaturesRefused = {
    expr = throws ((metadataLib [ "--all-features" ]).checkMetadataFeatures [ ] "ok");
    expected = true;
  };

  testNoHostSplit = {
    expr = (metadataLib null).splitHostFeatures;
    expected = false;
  };
}
