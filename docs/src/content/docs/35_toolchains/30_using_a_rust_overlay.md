---
title: Using a Rust overlay
---

:::tip
The [`toolchain` options of
`crate2nixConfig`](/crate2nix/35_toolchains/10_choosing_a_toolchain/) do this
for you. This page shows how to do it yourself.
:::

It's possible to use a Rust overlay such as `rust-overlay` with `crate2nix`.
This can be used for pinning the Rust toolchain version, or to use a newer toolchain version than is available in Nixpkgs.

In a flake with flake-parts:

```nix
# flake.nix
{
  # ...

  inputs = {
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    crate2nix.url = "github:nix-community/crate2nix";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # ...
  };

  outputs =
    inputs @ { self
    , nixpkgs
    , flake-parts
    , rust-overlay
    , crate2nix
    , ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      perSystem = { system, lib, inputs', ... }:
        let
          pkgs = import nixpkgs {
            inherit system;
            overlays = [ rust-overlay.overlays.default ];
          };

          # The toolchain that runs on the platform of the package set `p`.
          # Or: p.rust-bin.fromRustupToolchainFile ./rust-toolchain.toml
          toolchainFor = p: p.rust-bin.stable.latest.default;

          # Works for cross-compilation, too, see below.
          buildRustCrateForPkgs =
            pkgs:
            let
              toolchain = toolchainFor pkgs.pkgsBuildHost;
            in
            pkgs.buildRustCrate.override {
              rustc = toolchain;
              cargo = toolchain;
            };

          generatedCargoNix = inputs.crate2nix.tools.${system}.generatedCargoNix {
            name = "rustnix";
            src = ./.;
            # Runs `cargo metadata` to generate Cargo.nix.
            cargo = toolchainFor pkgs.pkgsBuildHost;
          };

          cargoNix = import generatedCargoNix {
            inherit pkgs buildRustCrateForPkgs;
          };
        in
          rec {
            checks = {
              rustnix = cargoNix.rootCrate.build.override {
                runTests = true;
              };
            };

            packages = {
              rustnix = cargoNix.rootCrate.build;
              default = packages.rustnix;
            };
          };
    };
}
```

This keeps nixpkgs' own `rustc` and `cargo` untouched, so other packages from
nixpkgs are not rebuilt with your toolchain, and it avoids the infinite
recursion that overriding `rustc`/`cargo` in a global overlay can cause with
`rust-overlay` (see [#411](https://github.com/nix-community/crate2nix/issues/411)).

## Cross-compilation

crate2nix calls `buildRustCrateForPkgs` with different package sets: that of the
target for the crates of your program (including their `build.rs`), and its
`buildPackages` for proc-macros, build dependencies and everything they depend on.
Two things matter:

* Use the `pkgs` argument that the function receives, not the outer `pkgs`.
* Take the toolchain from its `pkgsBuildHost`. A compiler has to *run* on the
  machine that builds and to *generate code* for the target, which is what
  `pkgs.pkgsBuildHost.rust-bin` gives you, with the target's standard library.
  `pkgs.rust-bin` without `pkgsBuildHost` is a compiler that runs on the target.

In a native build, all of these are the same. `pkgsBuildHost` also gives proc-macros
and build dependencies the toolchain of a native build, so that their derivations can
be shared with it.

To cross-compile, call `Cargo.nix` with the package set of the target. `pkgsStatic`
counts as one, too:

```nix
cargoNixAarch64 = import generatedCargoNix {
  pkgs = pkgs.pkgsCross.aarch64-multiplatform-musl;
  inherit buildRustCrateForPkgs;
};
```

For statically linked binaries with musl, see [Static binaries with
musl](/crate2nix/30_building/40_static_binaries/).
