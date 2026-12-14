# JSON mode: applies workspace/.cargo/config.toml (`src` is the workspace).
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; } }:
(import ../../lib/build-from-json.nix {
  inherit pkgs;
  src = ./workspace;
  resolvedJson = ./workspace/Cargo.json;
  crate2nixConfig.dotCargoConfig = true;
}).rootCrate.build
