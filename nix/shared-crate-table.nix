# The derivations of all members of a workspace, computed twice for
# `featureUnification`: `actual` over the shared crate derivation table
# (`allWorkspaceMembers`, `internal.builtRustCratesForRoots` and, with
# featureUnification = "workspace", the members' `.build`s, which share
# `internal.workspaceBuiltRustCrates`), `expected` with unshared per-member
# memoization. Each is the lines of a text file; only drvPaths are in them,
# nothing is built. ../tests.nix evaluates this in the sandbox.
{ nixpkgs
, system
, # The generated Cargo.nix of the workspace.
  cargoNix
, # A package set of `pkgsCross`, or null for the native one.
  cross ? null
, featureUnification
}:
let
  nativePkgs = import nixpkgs { inherit system; config = { }; overlays = [ ]; };
  testPkgs = if cross == null then nativePkgs else nativePkgs.pkgsCross.${cross};
  inherit (nativePkgs) lib;
  drvPath = drv: builtins.unsafeDiscardStringContext drv.drvPath;
  # symlinkJoin keeps its `paths` as output paths (strings).
  outPath = drv: builtins.unsafeDiscardStringContext "${drv}";
  inherit (testPkgs.callPackage cargoNix { crate2nixConfig = { inherit featureUnification; }; }) internal workspaceMembers allWorkspaceMembers;
  packageIds = lib.mapAttrsToList (_: m: m.packageId) workspaceMembers;
  buildRustCrateForPkgsFunc =
    internal.buildRustCrateForPkgsWithOverrides testPkgs.defaultCrateOverrides;
  withTests = internal.builtRustCratesForRoots {
    inherit packageIds buildRustCrateForPkgsFunc;
    features = [ "default" ];
    runTests = true;
  };
  # Passing buildRustCrateForPkgsFunc explicitly bypasses the crate
  # table that members share with featureUnification = "workspace".
  unshared =
    packageId:
    (internal.builtRustCratesWithFeatures {
      inherit packageId buildRustCrateForPkgsFunc;
      features = [ "default" ];
      runTests = false;
    }).crates.${packageId};
  unsharedLinkedTests =
    packageId:
    internal.buildRustCrateWithFeatures {
      inherit packageId buildRustCrateForPkgsFunc;
      runTests = true;
    };
  perMemberWithTests =
    packageId:
    (internal.builtRustCratesWithFeatures {
      inherit packageId buildRustCrateForPkgsFunc;
      features = [ "default" ];
      runTests = true;
    }).crates.${packageId};
  line =
    member: kind: drv:
    "${member} ${kind} ${drvPath drv}";
in
assert lib.assertMsg (builtins.length packageIds > 1) "expected several members";
{
  expected = lib.concatLists
    (
      lib.mapAttrsToList
        (name: m: [
          (line name "build" (unshared m.packageId))
          (line name "members" m.build)
          (line name "tests" (perMemberWithTests m.packageId))
          (line name "linked-tests" (unsharedLinkedTests m.packageId))
        ])
        workspaceMembers
    ) ++ [
    "paths ${
      toString (map (m: outPath m.build) (builtins.attrValues workspaceMembers))
    }"
  ];
  actual = lib.concatLists
    (
      lib.mapAttrsToList
        (name: m: [
          (line name "build" m.build)
          (line name "members" allWorkspaceMembers.members.${name})
          (line name "tests" withTests.${m.packageId})
          (line name "linked-tests" (m.build.override { runTests = true; }))
        ])
        workspaceMembers
    ) ++ [
    "paths ${
      toString (map outPath allWorkspaceMembers.paths)
    }"
  ];
}
