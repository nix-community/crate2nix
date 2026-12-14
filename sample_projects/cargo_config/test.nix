# Applies .cargo/config.toml and .cargo/config.toml of its parent directory,
# and sets the variables in `allCrates.env`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig = {
    dotCargoConfig = true;
    # Set in the derivation: only overridden by `force = true`.
    allCrates.env = {
      FORCED_VAR = "from-nix";
      KEPT_VAR = "from-nix";
    };
  };
}).rootCrate.build
