# Applies .cargo/config.toml and .cargo/config.toml of its parent directory.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  dotCargoConfig = true;
  # Set in the derivation: only overridden by `force = true`.
  crateConfig = {
    FORCED_VAR = "from-nix";
    KEPT_VAR = "from-nix";
  };
}).rootCrate.build
