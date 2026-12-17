{ pkgs, lib, crate2nix }:
let
  cargoNixLib = import ../lib.nix;
  crate = crateName: attrs: {
    inherit crateName;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${crateName}";
  } // attrs;
  dep = packageId: { name = packageId; inherit packageId; };
  crates = {
    a = crate "a" {
      dependencies = [
        (dep "shared")
        (dep "macros")
        ((dep "unused") // { target = _: false; })
      ];
      buildDependencies = [ (dep "shared") ];
      devDependencies = [ (dep "testing") ];
    };
    b = crate "b" {
      dependencies = [ ((dep "shared") // { features = [ "extra" ]; rename = "other"; }) ];
    };
    shared = crate "shared" { features.extra = [ ]; resolvedDefaultFeatures = [ "extra" ]; };
    macros = crate "macros" { procMacro = true; dependencies = [ (dep "shared") ]; };
    testing = crate "testing" { };
    unused = crate "unused" { };
  };
  projectFor = testPkgs: config: cargoNixLib.cargoNix {
    cargoNixArgs = { };
    args = {
      pkgs = testPkgs;
      inherit lib;
      inherit (testPkgs) fetchurl stdenv defaultCrateOverrides;
      buildRustCrateForPkgs = _: throw "must not instantiate a crate";
      rootFeatures = [ "default" ];
      strictDeprecation = false;
      targetFeatures = [ ];
      extraTargetFlags = { };
      release = true;
      crate2nixConfig = config;
      crate2nixConfigFile = null;
    };
    localCratesSrc = path: /fake + path;
    resolverVersion = "2";
    workspaceMembers = { inherit (builtins.mapAttrs (id: _: id) crates) a b; };
    profilesFromCargoToml = { };
    dotCargoConfigDirs = [ ];
    cargoMetadataFeatureOptions = [ ];
    inherit crates;
  };
  project = projectFor pkgs {
    allCrates.targetPlatform.extraRustcOpts = [ "--cfg=target_only" ];
    crates.shared.overrideBuildRustCrateArgs = _: throw "must not evaluate opaque overrides";
  };
  graph = project.crateGraph { };
  root = graph: kind: id: graph.nodes.${graph.roots.${kind}.${id}};
  dependency = graph: node: kind: id:
    graph.nodes.${(lib.findFirst (edge: edge.packageId == id) (throw "no edge") node.${kind}).node};
  a = root graph "build" "a";
  b = root graph "build" "b";
  sharedA = dependency graph a "dependencies" "shared";
  sharedB = dependency graph b "dependencies" "shared";
  hostShared = dependency graph a "buildDependencies" "shared";
  macros = dependency graph a "dependencies" "macros";
  metadata = (projectFor pkgs { featureUnification = "metadata"; }).crateGraph { };
  configuredSource = pkgs.writeText "test-source" "not built";
  withSource = (projectFor pkgs {
    crates.shared.src = configuredSource;
  }).crateGraph { };
  withTests = project.crateGraph { roots = { build = [ "a" ]; test = [ "a" ]; }; };
  dropped = (projectFor pkgs { crates.macros.dropDependencies = true; }).crateGraph {
    roots = { build = [ "a" ]; test = [ ]; };
  };
in
{
  testCrateGraphPackageFeatures = {
    expr = {
      inherit (sharedA) features;
      other = sharedB.features;
      rename = (builtins.head b.dependencies).rename;
      packages = builtins.attrNames graph.packages;
      cfgPredicateOmitted = !((builtins.elemAt graph.packages.a.dependencies 2) ? target);
      flags = sharedA.config.extraRustcOpts;
      hostFlags = hostShared.config.extraRustcOpts or [ ];
      roles = map (node: node.forBuildPlatform) [ sharedA hostShared macros ];
      functionsOmitted = sharedA.config.overrideBuildRustCrateArgs;
    };
    expected = {
      features = [ ];
      other = [ "extra" ];
      rename = "other";
      packages = [ "a" "b" "macros" "shared" ];
      cfgPredicateOmitted = true;
      flags = [ "--cfg=target_only" ];
      hostFlags = [ ];
      roles = [ false true true ];
      functionsOmitted = [ ];
    };
  };
  testCrateGraphTestDependencies = {
    expr = {
      build = map (d: d.packageId) (root withTests "build" "a").dependencies;
      test = map (d: d.packageId) (root withTests "test" "a").dependencies;
      rootIdsDiffer = withTests.roots.build.a != withTests.roots.test.a;
    };
    expected = {
      build = [ "shared" "macros" ];
      test = [ "shared" "macros" "testing" ];
      rootIdsDiffer = true;
    };
  };
  testCrateGraphDroppedDependencies = {
    expr = (dependency dropped (root dropped "build" "a") "dependencies" "macros").dependencies;
    expected = [ ];
  };
  testCrateGraphJsonRoundtrip = {
    expr = builtins.fromJSON (builtins.toJSON graph) == graph;
    expected = true;
  };
  testCrateGraphMetadataRoles = {
    expr =
      let
        rootA = root metadata "build" "a";
        target = dependency metadata rootA "dependencies" "shared";
        host = dependency metadata rootA "buildDependencies" "shared";
      in
      {
        target = target.forBuildPlatform;
        host = host.forBuildPlatform;
        features = target.features == host.features;
      };
    expected = { target = false; host = true; features = true; };
  };
  testCrateGraphSourceAndNoContext = {
    expr = {
      src = (dependency withSource (root withSource "build" "a") "dependencies" "shared").src;
      context = builtins.getContext (builtins.toJSON withSource);
    };
    expected = {
      src = builtins.unsafeDiscardStringContext (toString configuredSource);
      context = { };
    };
  };
  testCrateGraphInvalidConfig = {
    expr = (builtins.tryEval (builtins.deepSeq
      ((projectFor pkgs {
        crates.nonexistent.extraRustcOpts = [ "--cfg=nonexistent" ];
      }).crateGraph { })
      true)).success;
    expected = false;
  };
  testCrateGraphCross = {
    expr =
      let
        cross = (projectFor pkgs.pkgsCross.aarch64-multiplatform { }).crateGraph { };
        rootA = root cross "build" "a";
      in
      {
        target = rootA.platform;
        host = (dependency cross rootA "dependencies" "macros").platform;
      };
    expected = {
      target = pkgs.pkgsCross.aarch64-multiplatform.stdenv.hostPlatform.config;
      host = pkgs.stdenv.hostPlatform.config;
    };
  };
}
