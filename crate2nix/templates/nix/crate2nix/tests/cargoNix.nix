{ pkgs, lib, crate2nix }:
let
  cargoNixLib = import ../lib.nix;
  cargoNixFor = cargoNixForConfig [ ];
  cargoNixForConfig = crate2nixConfig: crates: cargoNixLib.cargoNix {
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
      inherit crate2nixConfig;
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
      nestedCrates = [ "/nested" ];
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
      members = lib.genAttrs [ "app" "other" ] (_: [ "benchesBuild" "build" "checks" "debug" "devInputs" "doc" "docWithDependencies" "examplesBuild" "packageId" "runTests" "testBuildOnly" "testRunner" ]);
      packageIds = { app = "app"; other = "other 0.1.0"; };
      top = [ "allWorkspaceMembers" "allWorkspaceMembersChecks" "allWorkspaceMembersDevInputs" "allWorkspaceMembersDoc" "allWorkspaceMembersTestBuildOnly" "checks" "crate2nixConfig" "crate2nixConfigCrates" "crate2nixConfigLayers" "crateGraph" "crateGraphJson" "defaultLocalCratesFileset" "internal" "rustProjectJson" "workspaceMembers" ];
    };
  };

  testNestedCratesNotPassedOn = {
    expr = crates.app ? nestedCrates;
    expected = false;
  };

  testSkipNestedCratesOverrideBase = {
    expr =
      let
        c = (cargoNixForConfig { baseConfig = "0.16"; skipNestedCrates = false; } {
          app = {
            crateName = "app";
            version = "0.1.0";
            edition = "2021";
            localCrate = "/app";
            nestedCrates = [ "/nested" ];
          };
        }).internal.crates.app;
      in
      { inherit (c) localCrate; nested = c ? nestedCrates; };
    expected = {
      localCrate = { relativePath = "/app"; src = /fake/root/app; };
      nested = false;
    };
  };

  # `crates.<key>.skipNestedCrates` decides for one crate, over the option
  # of the whole build.
  testSkipNestedCratesPerCrate = {
    expr =
      let
        crate = name: {
          crateName = name;
          version = "0.1.0";
          edition = "2021";
          localCrate = "/${name}";
          nestedCrates = [ "/nested" ];
        };
        input = { app = crate "app"; other = crate "other"; };
        nested = config: lib.mapAttrs (_: c: c.localCrate ? nestedCrates) (cargoNixForConfig config input).internal.crates;
      in
      {
        keepApp = nested { baseConfig = "0.16"; crates.app.skipNestedCrates = false; };
        onlyApp = nested { crates.app.skipNestedCrates = true; };
        keepAppSrc = (cargoNixForConfig { skipNestedCrates = true; crates.app.skipNestedCrates = false; } input).internal.crates.app.localCrate;
      };
    expected = {
      keepApp = { app = false; other = true; };
      onlyApp = { app = true; other = false; };
      keepAppSrc = { relativePath = "/app"; src = /fake/root/app; };
    };
  };

  testLocalCrateSourceFilter =
    let
      filter = cargoNix.internal.localCrateSourceFilter {
        src = /fake/root/app;
        nestedCrates = [ "/nested" "/a/b" ];
      };
    in
    {
      expr = map (p: filter p "directory") [ /fake/root/app/nested /fake/root/app/a /fake/root/app/a/b /fake/root/app/src /fake/root/app/nested2 ];
      expected = [ false true false true true ];
    };
}
