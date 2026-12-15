{ lib, pkgs, crate2nix }:
let
  # `shared` is used by the root crate for the target, as a build dependency
  # and by a proc-macro, each time with a feature of its own.
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crateConfigs = lib.mapAttrs crate {
    "root" = {
      dependencies = [
        { name = "shared"; packageId = "shared"; }
        { name = "pm"; packageId = "pm"; }
      ];
      buildDependencies = [
        { name = "shared"; packageId = "shared"; features = [ "host" ]; }
      ];
      devDependencies = [
        { name = "dev"; packageId = "dev"; }
      ];
    };
    "member" = {
      dependencies = [
        { name = "shared"; packageId = "shared"; features = [ "member" ]; }
      ];
    };
    "pm" = {
      procMacro = true;
      dependencies = [
        { name = "shared"; packageId = "shared"; features = [ "pm" ]; }
      ];
    };
    "dev" = {
      dependencies = [
        { name = "shared"; packageId = "shared"; features = [ "dev" ]; }
      ];
    };
    "shared" = {
      dependencies = [
        { name = "leaf"; packageId = "leaf"; }
      ];
      features = {
        "default" = [ ];
        "host" = [ ];
        "pm" = [ ];
        "dev" = [ ];
        "member" = [ ];
      };
    };
    "leaf" = { };
  };
  memberIds = [ "root" "member" ];

  # Returns the config passed to buildRustCrate in place of a derivation.
  plain = crateConfig: crateConfig;
  # Like `plain`, but every call returns a distinct value: attribute sets
  # containing a function only compare equal if they are the same value, so
  # `==` tells whether two crates are the same instance.
  marked = crateConfig: crateConfig // { instance = x: x; };

  # The template functions as included in a Cargo.nix with these crates.
  crate2nixWith =
    { resolverVersion
    , featureUnification ? "package"
    , buildRustCrate ? plain
    , buildRustCrateForPkgs ? (_: buildRustCrate)
    , pkgs' ? pkgs
    , crates ? crateConfigs
    }:
    pkgs'.callPackage ./cargoNixInternal.nix {
      inherit crates buildRustCrateForPkgs;
      rootFeatures = [ "default" ];
      workspaceMemberIds = memberIds;
      inherit resolverVersion featureUnification;
    };
  builtCrates =
    { runTests ? false, ... }@args:
    (crate2nixWith (builtins.removeAttrs args [ "runTests" ])).builtRustCratesWithFeatures {
      packageId = "root";
      features = [ "default" ];
      inherit runTests;
    };
  root = args: (builtCrates args).crates.root;

  named = name: lib.findFirst (d: d.crateName == name) (throw "no ${name}");
  # The `shared` crate as the root crate gets it for the target, as a build
  # dependency and through the proc-macro.
  sharedUses = root: {
    target = named "shared" root.dependencies;
    build = named "shared" root.buildDependencies;
    procMacro = named "shared" (named "pm" root.dependencies).dependencies;
  };
  # A package set that cross-compiles from this platform.
  pkgsCross = pkgs.pkgsCross.${if pkgs.stdenv.hostPlatform.isAarch64 then "gnu64" else "aarch64-multiplatform"};
  # Like `plain`, and records the platform the crate is built for.
  recording = p: crateConfig: crateConfig // { platform = p.stdenv.hostPlatform.config; };
  sharedFeatures = root: lib.mapAttrs (_: shared: shared.features) (sharedUses root);
  split = {
    target = [ "default" ];
    build = [ "default" "host" "pm" ];
    procMacro = [ "default" "host" "pm" ];
  };
in
{
  testResolver1MergesHostFeatures = {
    expr = sharedFeatures (root { resolverVersion = "1"; });
    expected = {
      target = [ "default" "host" "pm" ];
      build = [ "default" "host" "pm" ];
      procMacro = [ "default" "host" "pm" ];
    };
  };

  testResolver2SplitsHostFeatures = {
    expr = map (resolverVersion: sharedFeatures (root { inherit resolverVersion; })) [ "2" "3" ];
    expected = [ split split ];
  };

  # Only the crates for the target get the features of dev-dependencies.
  testResolver2DevDependencies = {
    expr = sharedFeatures (root { resolverVersion = "2"; runTests = true; });
    expected = split // { target = [ "default" "dev" ]; };
  };

  # The root crate built for the build platform, here as a build dependency
  # of its dev-dependency, does not get dev-dependencies.
  testResolver2HostRootWithoutDevDependencies = {
    expr =
      let
        crates = crateConfigs // {
          dev = crateConfigs.dev // {
            buildDependencies = [{ name = "root"; packageId = "root"; }];
          };
        };
        tested = root { resolverVersion = "2"; runTests = true; inherit crates; };
      in
      map (d: d.crateName) (named "root" (named "dev" tested.dependencies).buildDependencies).dependencies;
    expected = [ "shared" "pm" ];
  };

  testResolver2WorkspaceUnification = {
    expr =
      let
        builds = lib.genAttrs memberIds (packageId:
          ((crate2nixWith { resolverVersion = "2"; featureUnification = "workspace"; }).builtRustCratesWithFeatures {
            inherit packageId;
            features = [ "default" ];
            runTests = false;
          }).crates.${packageId});
      in
      {
        root = sharedFeatures builds.root;
        member = (named "shared" builds.member.dependencies).features;
      };
    expected = {
      root = split // { target = [ "default" "member" ]; };
      member = [ "default" "member" ];
    };
  };

  # The build-time crates have their own derivations, which build
  # dependencies and proc-macros share; with resolver "1" there is only one.
  testResolver2SharesHostCrates = {
    expr = map
      (resolverVersion:
        let
          uses = sharedUses (root { inherit resolverVersion; buildRustCrate = marked; });
        in
        {
          targetIsBuild = uses.target == uses.build;
          buildIsProcMacro = uses.build == uses.procMacro;
        })
      [ "1" "2" ];
    expected = [
      { targetIsBuild = true; buildIsProcMacro = true; }
      { targetIsBuild = false; buildIsProcMacro = true; }
    ];
  };

  testResolver2CrossCompiling = {
    expr =
      sharedFeatures (root { resolverVersion = "2"; pkgs' = pkgsCross; });
    expected = split;
  };

  # A build dependency that only the build platform needs gets its features,
  # as cargo filters build dependencies for the build platform.
  testResolver2BuildPlatformBuildDependency = {
    expr =
      let
        buildPlatform = pkgsCross.stdenv.buildPlatform.rust.rustcTarget;
        crates = crateConfigs // {
          root = crateConfigs.root // {
            buildDependencies = crateConfigs.root.buildDependencies ++ [{
              name = "leaf";
              packageId = "leaf";
              features = [ "build" ];
              target = { target, features }: target.name == buildPlatform;
            }];
          };
          leaf = crateConfigs.leaf // { features = { "build" = [ ]; }; };
        };
        built = root {
          resolverVersion = "2";
          pkgs' = pkgsCross;
          inherit crates;
          buildRustCrateForPkgs = recording;
        };
        leaf = named "leaf" built.buildDependencies;
      in
      { inherit (leaf) features platform; };
    expected = {
      # Not `default`, which leaf does not declare.
      features = [ "build" ];
      platform = pkgs.stdenv.hostPlatform.config;
    };
  };

  # debugCrate keeps its flat feature map with resolver "1".
  testDebugCrateMergedFeatures = {
    expr = map
      (resolverVersion:
        builtins.attrNames
          ((crate2nixWith { inherit resolverVersion; }).debugCrate {
            packageId = "root";
          }).internal.mergedPackageFeatures)
      [ "1" "2" ];
    expected = [
      [ "leaf" "pm" "root" "shared" ]
      [ "host" "target" ]
    ];
  };

  # builtRustCratesForRoots gives the same results as the builds of the
  # members, also when cross-compiling.
  testResolver2ForRootsSameAsPerRoot = {
    expr = lib.concatMap
      (pkgs': lib.concatMap
        (featureUnification:
          map
            (runTests:
              let
                c = crate2nixWith {
                  resolverVersion = "2";
                  inherit featureUnification pkgs';
                  buildRustCrateForPkgs = recording;
                };
                perRoot = lib.genAttrs memberIds (packageId:
                  (c.builtRustCratesWithFeatures {
                    inherit packageId runTests;
                    features = [ "default" ];
                  }).crates.${packageId});
                forRoots = c.builtRustCratesForRoots {
                  inherit runTests;
                  packageIds = memberIds;
                  features = [ "default" ];
                  buildRustCrateForPkgsFunc = recording;
                };
              in
              forRoots == perRoot)
            [ false true ])
        [ "package" "workspace" ])
      [ pkgs pkgsCross ];
    expected = lib.replicate 8 true;
  };
}
