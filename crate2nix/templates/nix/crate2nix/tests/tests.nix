{ pkgs
, lib
}:
let
  crate2nix = pkgs.callPackage ./cargoNixInternal.nix { };
  testFiles = [
    "argumentDefaults"
    "builtRustCratesForRoots"
    "cargoNix"
    "cargoProfiles"
    "clippyChecks"
    "crate2nixConfig"
    "crateGraph"
    "defaultCrateOverrides"
    "dependencyDerivations"
    "dependencyFeatures"
    "devInputs"
    "diffDefaultPackageFeatures"
    "docs"
    "dotCargoConfig"
    "enableFeatures"
    "examplesAndBenches"
    "expandFeatures"
    "filterEnabledDependencies"
    "ignoredTestingSettings"
    "jsonModeIgnoredOptions"
    "makeDefaultTarget"
    "metadataFeatures"
    "nextestNames"
    "packageFeatures"
    "resolverVersion"
    "rustProject"
    "searchCrateInOverriddenSrc"
    "sharedMemberChecks"
    "targetArch"
    "toolchain"
    "workspaceBuiltRustCrates"
    "workspaceFeatures"
  ];
  testsInFile = f:
    let
      tests = (pkgs.callPackage (./. + "/${f}.nix")) { inherit crate2nix; };
      prefixedTests = lib.mapAttrs' (n: v: lib.nameValuePair "${n} in ${f}.nix" (if builtins.isAttrs v then v else { })) tests;
    in
    assert builtins.isAttrs prefixedTests;

    prefixedTests;
  all = lib.foldl (cum: f: cum // (testsInFile f)) { } testFiles;
in
all
