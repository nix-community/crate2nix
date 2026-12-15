# `cargoNixInternal` (../default.nix) with the libraries that `cargoNix`
# passes to it, for `pkgs.callPackage` in the tests.
let
  cargoNixInternal = import ../default.nix;
in
{
  __functionArgs = builtins.functionArgs cargoNixInternal;
  __functor =
    _: args:
    cargoNixInternal (
      {
        dotCargoConfigLib = import ../cargo-config.nix { inherit (args) lib; };
        crate2nixConfigLib = import ../config.nix { inherit (args) lib; };
      }
      // args
    );
}
