# Applies the given settings instead of .cargo/config.toml.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.dotCargoConfig = {
    build.rustflags = "--cfg from_build";
    env.PLAIN_VAR = "attrset";
  };
}).rootCrate.build
