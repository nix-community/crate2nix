{ lib, pkgs, crate2nix }:
let
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crates = {
    "pkg_root" = crate "root" {
      dependencies = [
        { name = "dep"; packageId = "pkg_dep"; }
        { name = "pm"; packageId = "pkg_pm"; }
      ];
      buildDependencies = [
        { name = "build_dep"; packageId = "pkg_build_dep"; }
      ];
    };
    "pkg_dep" = crate "dep" { };
    "pkg_pm" = crate "pm" { procMacro = true; };
    "pkg_build_dep" = crate "build_dep" { };
  };
  # The template functions as included in a Cargo.nix with these crates,
  # called with `args`.
  crate2nixWith = args: pkgs.callPackage ../default.nix ({
    inherit crates;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "pkg_root" ];
    # A profile that adds no flags to these crates (there is no final
    # artifact to apply LTO to), so that only the crate config's flags show.
    profilesFromCargoToml.release = { lto = true; strip = "none"; };
  } // args);
  # Returns the config passed to `buildRustCrate` instead of a derivation.
  buildRustCrateForPkgsFunc = _: crateConfig: crateConfig;
  # The `buildRustCrate` arguments of the root crate and of its dependencies.
  builtWith =
    args:
    let
      root = ((crate2nixWith args).builtRustCratesWithFeatures {
        packageId = "pkg_root";
        features = [ "default" ];
        inherit buildRustCrateForPkgsFunc;
        runTests = false;
      }).crates.pkg_root;
    in
    {
      inherit root;
      dep = builtins.elemAt root.dependencies 0;
    };
  # The proc-macro and the build dependency, built for the build platform.
  buildPlatformCratesWith =
    args:
    let
      root = (builtWith args).root;
    in
    {
      pm = builtins.elemAt root.dependencies 1;
      build_dep = builtins.head root.buildDependencies;
    };
  opts = args: lib.mapAttrs (_: c: c.extraRustcOpts) (builtWith args);
in
{
  testNoCrateConfig = {
    expr = opts { };
    expected = { root = [ ]; dep = [ ]; };
  };

  # An attribute set applies to every crate, dependencies included.
  testAttrsApplyToAllCrates = {
    expr = lib.mapAttrs (_: c: { inherit (c) extraRustcOpts codegenUnits; }) (builtWith {
      crateConfig = {
        extraRustcOpts = [ "--cfg" "everywhere" ];
        codegenUnits = 16;
      };
    });
    expected = {
      root = { extraRustcOpts = [ "--cfg" "everywhere" ]; codegenUnits = 16; };
      dep = { extraRustcOpts = [ "--cfg" "everywhere" ]; codegenUnits = 16; };
    };
  };

  # extraRustcOpts is appended to the one crate2nix sets, so the options for
  # `targetFeatures` are kept.
  testListsAreAppended = {
    expr = (opts {
      targetFeatures = [ "fma" ];
      crateConfig = { extraRustcOpts = [ "-C" "debuginfo=1" ]; };
    }).root;
    expected = [ "-C target-feature=+fma" "-C" "debuginfo=1" ];
  };

  # Lists that are not additional flags or inputs replace the ones crate2nix
  # sets, like other values.
  testOtherListsReplace = {
    expr = (builtWith { crateConfig = { features = [ "extra" ]; }; }).root.features;
    expected = [ "extra" ];
  };

  # Only additional flags and inputs are appended; other lists replace.
  testWhichListsAreAppended = {
    expr = (crate2nixWith {
      crateConfig = {
        extraRustcOpts = [ "new" ];
        extraRustcOptsForBuildRs = [ "new" ];
        extraLinkFlags = [ "new" ];
        buildInputs = [ "new" ];
        nativeBuildInputs = [ "new" ];
        propagatedBuildInputs = [ "new" ];
        features = [ "new" ];
        crateBin = [ "new" ];
        type = [ "new" ];
      };
    }).applyCrateConfig {
      extraRustcOpts = [ "old" ];
      extraRustcOptsForBuildRs = [ "old" ];
      extraLinkFlags = [ "old" ];
      buildInputs = [ "old" ];
      nativeBuildInputs = [ "old" ];
      propagatedBuildInputs = [ "old" ];
      features = [ "old" ];
      crateBin = [ "old" ];
      type = [ "old" ];
    };
    expected = {
      extraRustcOpts = [ "old" "new" ];
      extraRustcOptsForBuildRs = [ "old" "new" ];
      extraLinkFlags = [ "old" "new" ];
      buildInputs = [ "old" "new" ];
      nativeBuildInputs = [ "old" "new" ];
      propagatedBuildInputs = [ "old" "new" ];
      features = [ "new" ];
      crateBin = [ "new" ];
      type = [ "new" ];
    };
  };

  # Other values replace the ones crate2nix sets.
  testOtherValuesReplace = {
    expr = lib.getAttrs [ "edition" "release" ]
      (builtWith { crateConfig = { edition = "2018"; release = false; }; }).root;
    expected = { edition = "2018"; release = false; };
  };

  # A function is called with the `buildRustCrate` arguments of each crate.
  testFunctionPerCrate = {
    expr = opts {
      crateConfig = crate: {
        extraRustcOpts = [ "--cfg" "all" ]
          ++ lib.optionals (crate.crateName == "root") [ "--cfg" "root_only" ];
      };
    };
    expected = {
      root = [ "--cfg" "all" "--cfg" "root_only" ];
      dep = [ "--cfg" "all" ];
    };
  };

  # `pkgs.callPackage` adds `override` and `overrideDerivation` to an
  # attribute set it returns and turns a function into a functor: neither
  # must end up in the crate's arguments.
  testCallPackageResults = {
    expr =
      let
        attrsResult = pkgs.callPackage ({ lib }: { extraRustcOpts = [ "a" ]; }) { };
        functionResult = pkgs.callPackage ({ lib }: crate: { extraRustcOpts = [ crate.crateName ]; }) { };
        rootOf = crateConfig: (builtWith { inherit crateConfig; }).root;
      in
      map (root: { inherit (root) extraRustcOpts; hasOverride = root ? override || root ? overrideDerivation; }) [
        (rootOf attrsResult)
        (rootOf functionResult)
      ];
    expected = [
      { extraRustcOpts = [ "a" ]; hasOverride = false; }
      { extraRustcOpts = [ "root" ]; hasOverride = false; }
    ];
  };

  # Crates built for the build platform get it, too.
  testAppliesToBuildPlatformCrates = {
    expr = lib.mapAttrs (_: c: c.extraRustcOpts) (buildPlatformCratesWith {
      crateConfig = { extraRustcOpts = [ "x" ]; };
    });
    expected = { pm = [ "x" ]; build_dep = [ "x" ]; };
  };

  # With featureUnification = "workspace", the shared crate table of the
  # workspace members applies it.
  testAppliesWithWorkspaceUnification = {
    expr = (
      (crate2nixWith {
        featureUnification = "workspace";
        buildRustCrateForPkgs = buildRustCrateForPkgsFunc;
        crateConfig = { extraRustcOpts = [ "x" ]; };
      }).workspaceBuiltRustCrates.build.crates.pkg_root
    ).extraRustcOpts;
    expected = [ "x" ];
  };

  # The shared crate table of `allWorkspaceMembers` applies it as well.
  testAppliesToBuiltRustCratesForRoots = {
    expr = ((crate2nixWith {
      crateConfig = { extraRustcOpts = [ "x" ]; };
    }).builtRustCratesForRoots {
      packageIds = [ "pkg_root" ];
      features = [ "default" ];
      inherit buildRustCrateForPkgsFunc;
      runTests = false;
    }).pkg_root.extraRustcOpts;
    expected = [ "x" ];
  };

  # `crateConfig` is deprecated: a warning, only when it is used.
  testCrateConfigWarning = {
    expr = map (args: (crate2nixWith args).crateConfigWarning != null) [
      { }
      { crateConfig = { }; }
      { crateConfig = { extraRustcOpts = [ "-g" ]; }; }
      { crateConfig = _: { }; }
    ];
    expected = [ false false true true ];
  };
}
