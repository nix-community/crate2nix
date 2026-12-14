# The options for the whole build can be set by modules: a module sets
# `rootFeatures` (and `featureUnification`, checked by evaluating).
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  cargoNix = pkgs.callPackage generatedCargoNix {
    crate2nixConfig = {
      rootFeatures = [ "default" "extra" ];
      featureUnification = "workspace";
    };
  };
in
assert cargoNix.crate2nixConfig.featureUnification == "workspace";
cargoNix.rootCrate.build
