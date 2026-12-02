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
      ];
    };
    "pkg_dep" = crate "dep" { };
  };
  # The template functions as included in a Cargo.nix with these crates,
  # called with `args`.
  crate2nixWith = args: pkgs.callPackage ../default.nix ({
    inherit crates;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "pkg_root" ];
  } // args);
  # Returns the config passed to `buildRustCrate` instead of a derivation.
  buildRustCrateForPkgsFunc = _: crateConfig: crateConfig;
  # The `buildRustCrate` arguments of the root crate and of its dependency.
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
      dep = builtins.head root.dependencies;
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

  # Lists are appended to the ones crate2nix sets, so the options for
  # `targetFeatures` are kept.
  testListsAreAppended = {
    expr = (opts {
      targetFeatures = [ "fma" ];
      crateConfig = { extraRustcOpts = [ "-C" "debuginfo=1" ]; };
    }).root;
    expected = [ "-C target-feature=+fma" "-C" "debuginfo=1" ];
  };

  # Other values replace the ones crate2nix sets.
  testOtherValuesReplace = {
    expr = (builtWith { crateConfig = { edition = "2018"; release = false; }; }).root.edition;
    expected = "2018";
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
}
