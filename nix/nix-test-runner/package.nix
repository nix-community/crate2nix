let
  flakeInput = import ../flakeInput.nix;
in
{ pkgs
, crate2nixTools
, src ? builtins.fetchTree (flakeInput "nix-test-runner")
}:
let
  nixTestRunner = crate2nixTools.appliedCargoNix {
    name = "nix-test-runner";
    inherit src;
  };
in
nixTestRunner.rootCrate.build
