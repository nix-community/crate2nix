{ pkgs, lib, crate2nix }:
let
  cargoNixLib = import ../lib.nix;
  cargoNixFor = crates: cargoNixLib.cargoNix {
    cargoNixArgs = { };
    args = {
      inherit pkgs lib;
      inherit (pkgs) fetchurl stdenv;
      buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;
      defaultCrateOverrides = pkgs.defaultCrateOverrides;
      rootFeatures = [ "default" ];
      strictDeprecation = false;
      targetFeatures = [ ];
      extraTargetFlags = { };
      release = true;
      crate2nixConfig = [ ];
      crate2nixConfigFile = null;
    };
    localCratesSrc = path: /fake/root + path;
    resolverVersion = "2";
    workspaceMembers = { app = "app"; other = "other 0.1.0"; };
    profilesFromCargoToml = { };
    dotCargoConfigDirs = [ ];
    cargoMetadataFeatureOptions = [ ];
    inherit crates;
  };
  cargoNix = cargoNixFor {
    app = {
      crateName = "app";
      version = "0.1.0";
      edition = "2021";
      localCrate = "/app";
      dependencies = [
        "dep"
        { name = "renamed"; packageId = "dep2"; rename = "r"; }
      ];
      buildDependencies = [ "dep" ];
      devDependencies = [ "dep" ];
    };
    "other 0.1.0" = {
      crateName = "other";
      version = "0.1.0";
      edition = "2021";
      localCrate = { relativePath = null; src = /abs/other; };
    };
    dep = { crateName = "dep"; version = "1.0.0"; edition = "2021"; sha256 = "0"; };
  };
  crates = cargoNix.internal.crates;
in
{
  testPlainDependencies = {
    expr = { inherit (crates.app) dependencies buildDependencies devDependencies; };
    expected = {
      dependencies = [
        { name = "dep"; packageId = "dep"; }
        { name = "renamed"; packageId = "dep2"; rename = "r"; }
      ];
      buildDependencies = [{ name = "dep"; packageId = "dep"; }];
      devDependencies = [{ name = "dep"; packageId = "dep"; }];
    };
  };

  testLocalCrate = {
    expr = {
      inherit (crates.app) localCrate;
      other = crates."other 0.1.0".localCrate;
      dep = crates.dep ? localCrate || crates.dep ? src;
    };
    expected = {
      localCrate = { relativePath = "/app"; src = /fake/root/app; };
      other = { relativePath = null; src = /abs/other; };
      dep = false;
    };
  };

  testLocalCrateSrc = {
    expr = builtins.attrNames crates.app.src;
    expected = builtins.attrNames (lib.cleanSourceWith {
      filter = cargoNix.internal.sourceFilter;
      src = /fake/root/app;
    });
  };

  testMembers = {
    expr = {
      ids = cargoNix.internal.workspaceMemberIds;
      members = lib.mapAttrs (_: m: builtins.attrNames m) cargoNix.workspaceMembers;
      packageIds = lib.mapAttrs (_: m: m.packageId) cargoNix.workspaceMembers;
      top = builtins.attrNames cargoNix;
    };
    expected = {
      ids = [ "app" "other 0.1.0" ];
      members = lib.genAttrs [ "app" "other" ] (_: [ "build" "checks" "debug" "packageId" "runTests" "testBuildOnly" "testRunner" ]);
      packageIds = { app = "app"; other = "other 0.1.0"; };
      top = [ "allWorkspaceMembers" "allWorkspaceMembersChecks" "checks" "crate2nixConfig" "crate2nixConfigCrates" "crate2nixConfigLayers" "defaultLocalCratesFileset" "internal" "workspaceMembers" ];
    };
  };
}
