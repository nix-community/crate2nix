# Like test.nix, with the recommended crate2nixConfig: the variables in
# `allCrates.env`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  dotCargoConfig = true;
  crate2nixConfig = {
    # Set in the derivation: only overridden by `force = true`.
    allCrates.env = {
      FORCED_VAR = "from-nix";
      KEPT_VAR = "from-nix";
    };
  };
}).rootCrate.build
