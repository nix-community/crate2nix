{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
let
  inherit (pkgs) lib;
  packageCargoNix = pkgs.callPackage generatedCargoNix { };
  workspaceCargoNix = pkgs.callPackage generatedCargoNix { crate2nixConfig.featureUnification = "workspace"; };

  # The derivation of the shared crate in a build of a member.
  sharedOf = drv: lib.findFirst (dep: dep.crateName == "shared") (throw "no shared in ${drv.name}") drv.completeDeps;
  # The derivation of the shared crate in the test build of a member.
  sharedInTestsOf = cargoNix: member:
    (cargoNix.internal.builtRustCratesWithFeatures {
      packageId = cargoNix.workspaceMembers.${member}.packageId;
      features = [ "default" ];
      buildRustCrateForPkgsFunc = pkgs: pkgs.buildRustCrate;
      runTests = true;
    }).crates.shared;

  check = message: cond: lib.assertMsg cond "workspace_feature_unification: ${message}";

  package = {
    a = sharedOf packageCargoNix.workspaceMembers.member_a.build;
    b = sharedOf packageCargoNix.workspaceMembers.member_b.build;
  };
  workspace = {
    a = sharedOf workspaceCargoNix.workspaceMembers.member_a.build;
    b = sharedOf workspaceCargoNix.workspaceMembers.member_b.build;
    testA = sharedInTestsOf workspaceCargoNix "member_a";
    testB = sharedInTestsOf workspaceCargoNix "member_b";
  };
in
assert check "by default, each member resolves its own features"
  (package.a.drvPath != package.b.drvPath
    && package.a.crateFeatures == [ "a" "default" ]
    && package.b.crateFeatures == [ "b" "default" ]);
assert check "with workspace unification, both members share one build of shared"
  (workspace.a.drvPath == workspace.b.drvPath
    && workspace.a.crateFeatures == [ "a" "b" "default" ]);
assert check "with workspace unification, all test builds share one build of shared, with dev-dependency features"
  (workspace.testA.drvPath == workspace.testB.drvPath
    && workspace.testA.crateFeatures == [ "a" "b" "default" "dev" ]);
workspaceCargoNix.workspaceMembers.member_b.build.override {
  runTests = true;
}
