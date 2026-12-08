# An argument that is passed beats the modules, also `lib.mkForce`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  rootFeatures = [ "default" ];
  crate2nixConfig = { lib, ... }: {
    rootFeatures = lib.mkForce [ "default" "extra" ];
  };
}).rootCrate.build
