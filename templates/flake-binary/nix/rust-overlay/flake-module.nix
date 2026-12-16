{ inputs, ... }:
let
  overlays = [
    (import inputs.rust-overlay)
    (self: super: assert !(super ? rust-toolchain); {
      # Don't replace nixpkgs' `rustc` and `cargo` here: that rebuilds or
      # breaks the packages of nixpkgs that use them, and is an infinite
      # recursion if rust-toolchain depends on one of them. flake.nix passes
      # rust-toolchain to crate2nix instead.
      rust-toolchain = super.rust-bin.fromRustupToolchainFile ../../rust-toolchain.toml;
    })
  ];
in
{
  perSystem = { system, ... }: {
    _module.args.pkgs = import inputs.nixpkgs { inherit system overlays; config = { }; };
  };
}
