# Builds and tests the `flake-binary` template with this crate2nix.
#
# Calls the template's flake.nix with the inputs of crate2nix's flake, except
# for rust-overlay, which comes from the template's flake.lock, so that it is
# no input of crate2nix's flake.
# (The other checks avoid `fetchTree`, see crate2nix/flake-module.nix.)
#
# So it doesn't test the other inputs in the template's flake.lock: after
# updating that file, run `nix flake check` in a copy of the template.
{ lib, system, crate2nix, nixpkgs, flake-parts, devshell }:
let
  template = ../templates/flake-binary;
  lock = builtins.fromJSON (builtins.readFile (template + "/flake.lock"));
  inputs = {
    inherit self crate2nix nixpkgs flake-parts devshell;
    rust-overlay = builtins.fetchTree lock.nodes.${lock.nodes.${lock.root}.inputs.rust-overlay}.locked;
  };
  outputs = (import (template + "/flake.nix")).outputs inputs;
  self = outputs // { inherit inputs outputs; outPath = template; };

  inherit (outputs.packages.${system}) rust-toolchain rustnix;
in
# With nixpkgs' rustc replaced by rust-toolchain, these don't evaluate on Linux,
  # https://github.com/nix-community/crate2nix/issues/411.
assert builtins.isString rust-toolchain.drvPath;
assert builtins.isString outputs.devShells.${system}.default.drvPath;
assert lib.assertMsg (lib.elem rust-toolchain rustnix.nativeBuildInputs)
  "The flake-binary template does not build crates with its rust-toolchain.";
outputs.checks.${system}.rustnix
