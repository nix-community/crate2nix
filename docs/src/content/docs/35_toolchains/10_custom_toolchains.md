---
title: Custom Toolchains
---

One way to use a custom rust toolchain with `crate2nix` is to
import nixpkgs with an overlay for `rustc`.

Here is an example flake using [fenix]:

```nix

{
  description = "containix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    flake-utils.url = "github:numtide/flake-utils";
    crate2nix.url = "github:nix-community/crate2nix";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      fenix,
      crate2nix,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        toolchain = fenix.packages.${system}.stable.defaultToolchain;

        pkgs = import nixpkgs {
          inherit system;
          overlays = [
            (final: prev: {
              rustc = toolchain;
              cargo = toolchain;
            })
          ];
        };

        crate2nix' = pkgs.callPackage (import "${crate2nix}/tools.nix") {};
        cargoNix = crate2nix'.appliedCargoNix {
          name = "my-crate";
          src = ./.;
        };
      in
      {
        packages = {
          default = cargoNix.rootCrate.build;
        };
      }
    );
}

```

Overriding `rustc` and `cargo` in an overlay replaces them for all of nixpkgs,
which rebuilds every nixpkgs package that depends on them and, with
`rust-overlay`, can lead to infinite recursion (see
[#411](https://github.com/nix-community/crate2nix/issues/411)). To change the
toolchain only for the crates built by `crate2nix`, pass a
`buildRustCrateForPkgs` function instead, as shown in
[Using a Rust overlay](../20_using_a_rust_overlay/).

[fenix]: https://github.com/nix-community/fenix
