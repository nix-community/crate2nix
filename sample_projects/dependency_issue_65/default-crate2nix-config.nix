# Like default.nix, with the recommended crate2nixConfig: `rootFeatures`
# instead of `.override { features = ...; }`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.rootFeatures = [ "sqlite" ];
}).rootCrate.build
