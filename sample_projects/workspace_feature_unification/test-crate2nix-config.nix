# Like test.nix, with the recommended crate2nixConfig: `featureUnification`
# as an option gives the same derivations as the argument.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
let
  inherit (pkgs) lib;
  argument = pkgs.callPackage generatedCargoNix { featureUnification = "workspace"; };
  config = pkgs.callPackage generatedCargoNix {
    crate2nixConfig.featureUnification = "workspace";
  };
in
assert lib.assertMsg
  (argument.workspaceMembers.member_a.build.drvPath == config.workspaceMembers.member_a.build.drvPath
    && argument.workspaceMembers.member_b.build.drvPath == config.workspaceMembers.member_b.build.drvPath)
  "workspace_feature_unification: crate2nixConfig.featureUnification differs from the argument";
config.workspaceMembers.member_b.build.override { runTests = true; }
