{ lib, crate2nix }:
let
  exampleDependency = {
    name = "dep";
    packageId = "pkgid_dep";
    optional = true;
  };
  renamedDependency = {
    name = "dep";
    rename = "dep2";
    packageId = "pkgid_dep2";
    optional = true;
  };
in
{
  testWithNoEnabledDependencies = {
    expr = crate2nix.enableFeatures { }
      [ exampleDependency ]
      [ "default" ];
    expected = [ "default" ];
  };

  testWithDirectlyEnabledDependency = {
    expr = crate2nix.enableFeatures { }
      [ exampleDependency ]
      [ "default" "dep" ];
    expected = [ "default" "dep" ];
  };

  testWithDirectlyEnabledRenamedDependency = {
    expr = crate2nix.enableFeatures { }
      [ renamedDependency ]
      [ "default" "dep2" ];
    expected = [ "default" "dep2" ];
  };

  testWithIndirectlyEnabledDependency = {
    expr = crate2nix.enableFeatures { }
      [ exampleDependency ]
      [ "default" "dep/feat" ];
    expected = [ "default" "dep" "dep/feat" ];
  };

  testWithIndirectlyEnabledRenamedDependency = {
    expr = crate2nix.enableFeatures { }
      [ renamedDependency ]
      [ "default" "dep2/feat" ];
    expected = [ "default" "dep2" "dep2/feat" ];
  };

  testWithDuplicateDependencies = {
    expr = crate2nix.enableFeatures { }
      [ exampleDependency renamedDependency ]
      [ "default" "dep/feat" "dep2/feat" ];
    expected = [ "default" "dep" "dep/feat" "dep2" "dep2/feat" ];
  };

  testWithDisabledRenamedDependency = {
    expr = crate2nix.enableFeatures { }
      [ renamedDependency ]
      [ "default" "dep/feat" ];
    expected = [ "default" "dep/feat" ];
  };

  testWithImplicitFeatureInFeatureMap = {
    expr = crate2nix.enableFeatures
      { dep = [ "dep:dep" ]; other = [ "dep/feat" ]; }
      [ exampleDependency ]
      [ "dep/feat" "other" ];
    expected = [ "dep" "dep/feat" "other" ];
  };

  # Cargo defines no implicit feature `dep` when a feature names `dep:dep`.
  testWithDepSyntaxAddsNoImplicitFeature = {
    expr = crate2nix.enableFeatures
      { tls = [ "dep:dep" ]; }
      [ exampleDependency ]
      [ "dep:dep" "tls" ];
    expected = [ "dep:dep" "tls" ];
  };

  # The crate's own feature `dep` (not the dependency) stays off.
  testWithDepSyntaxAndSameNamedFeature = {
    expr = crate2nix.enableFeatures
      { dep = [ "tls" "extra" ]; tls = [ "dep:dep" ]; extra = [ ]; }
      [ exampleDependency ]
      [ "dep:dep" "tls" ];
    expected = [ "dep:dep" "tls" ];
  };

  testWithDepSyntaxRenamedDependency = {
    expr = crate2nix.enableFeatures
      { tls = [ "dep:dep2" ]; }
      [ renamedDependency ]
      [ "dep:dep2" "tls" ];
    expected = [ "dep:dep2" "tls" ];
  };

  # Like Cargo: `dep/feat` also enables the crate's own feature `dep`.
  testWithDependencyFeatureAndSameNamedFeature = {
    expr = crate2nix.enableFeatures
      { dep = [ "extra" ]; tls = [ "dep:dep" "dep/feat" ]; extra = [ ]; }
      [ exampleDependency ]
      [ "dep/feat" "dep:dep" "tls" ];
    expected = [ "dep" "dep/feat" "dep:dep" "tls" ];
  };

  testWithWeakDependencyFeatureAndSameNamedFeature = {
    expr = crate2nix.enableFeatures
      { dep = [ "extra" ]; tls = [ "dep:dep" "dep?/feat" ]; extra = [ ]; }
      [ exampleDependency ]
      [ "dep:dep" "dep?/feat" "tls" ];
    expected = [ "dep:dep" "dep?/feat" "tls" ];
  };

  testWithDependencyFeatureWithoutSameNamedFeature = {
    expr = crate2nix.enableFeatures
      { tls = [ "dep:dep" "dep/feat" ]; }
      [ exampleDependency ]
      [ "dep/feat" "dep:dep" "tls" ];
    expected = [ "dep/feat" "dep:dep" "tls" ];
  };

  testWithRenamedDependencyFeatureAndSameNamedFeature = {
    expr = crate2nix.enableFeatures
      { dep2 = [ "extra" ]; tls = [ "dep:dep2" "dep2/feat" ]; extra = [ ]; }
      [ renamedDependency ]
      [ "dep2/feat" "dep:dep2" "tls" ];
    expected = [ "dep2" "dep2/feat" "dep:dep2" "tls" ];
  };

  # An own feature `dep` that names no `dep:dep`: Cargo defines no implicit
  # feature `dep`, so the feature `dep` does not enable the dependency.
  testWithOwnSameNamedFeatureWithoutDepSyntax = {
    expr = crate2nix.enableFeatures
      { dep = [ "extra" ]; extra = [ ]; }
      [ exampleDependency ]
      [ "dep" "extra" ];
    expected = [ "dep" "extra" ];
  };
}
