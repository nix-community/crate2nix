---
title: Custom Toolchains
description: How to build the crates with another Rust toolchain than nixpkgs', e.g. from fenix.
---

:::tip
The [`toolchain` options of
`crate2nixConfig`](/crate2nix/30_building/36_crate2nix_config/#rust-toolchain) do this
for you. This page shows how to do it yourself.
:::

By default, crates are built with the `rustc` and `cargo` of your nixpkgs. To use
another toolchain, override them in the `buildRustCrate` function that builds the
crates, and leave the rest of nixpkgs alone.

Here is an example flake using [fenix]. For [rust-overlay], or if you
cross-compile, see [Using a Rust overlay](/crate2nix/35_toolchains/20_using_a_rust_overlay/).

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    crate2nix.url = "github:nix-community/crate2nix";
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, crate2nix, fenix, ... }:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          toolchain = fenix.packages.${system}.stable.defaultToolchain;
          crate2nixTools = pkgs.callPackage "${crate2nix}/tools.nix" { };
          cargoNix = crate2nixTools.appliedCargoNix {
            name = "my-crate";
            src = ./.;
            # Runs `cargo metadata` to generate Cargo.nix.
            cargo = toolchain;
            # Builds the crates.
            buildRustCrateForPkgs =
              pkgs:
              pkgs.buildRustCrate.override {
                rustc = toolchain;
                cargo = toolchain;
              };
          };
        in
        {
          default = cargoNix.rootCrate.build;
        }
      );
    };
}
```

With a checked-in `Cargo.nix`, pass the same `buildRustCrateForPkgs` to it:
`pkgs.callPackage ./Cargo.nix { buildRustCrateForPkgs = …; }`.

Notes:

* **Update `fenix`** if binaries fail to start on x86_64-linux because of missing
  shared libraries, e.g. `libssl.so.3: cannot open shared object file`: `rustc`
  links with its own `lld` there, which fenix has only wrapped for Nix since
  [November 2026](https://github.com/nix-community/fenix/pull/258).
* **Your `pkgs` count.** `crate2nix.tools.${system}.appliedCargoNix` builds with the
  nixpkgs that crate2nix pins (unless you make it follow yours), and never sees your
  overlays. `tools.nix` called with your `pkgs`, as above, uses yours.
* **To use [crate2nix's `buildRustCrate`](/crate2nix/30_building/50_build_rust_crate/)**
  with the toolchain, replace `pkgs.buildRustCrate` with
  `(crate2nix.lib.buildRustCrateForPkgs pkgs)`. For the [clippy
  checks](/crate2nix/30_building/50_checks/#clippy), also override `clippy` with the
  toolchain.

## Don't replace `rustc` in an overlay

Older versions of this page overrode `rustc` and `cargo` in a nixpkgs overlay. That
replaces them for all of nixpkgs: every nixpkgs package that needs them
is rebuilt instead of downloaded, and `rust-overlay` can fail with an infinite
recursion (see [#411](https://github.com/nix-community/crate2nix/issues/411)).

[fenix]: https://github.com/nix-community/fenix
[rust-overlay]: https://github.com/oxalica/rust-overlay
