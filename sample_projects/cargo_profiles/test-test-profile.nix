# The tests with the `test` profile (`testCargoProfile`), like `cargo test`;
# profiles apply only to them, the binary is built as without profiles.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.testCargoProfile = "test";
}).rootCrate.build.override {
  runTests = true;
  testCrateFlags = [ "--nocapture" ];
}
