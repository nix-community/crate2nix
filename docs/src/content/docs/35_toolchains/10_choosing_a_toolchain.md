---
title: Choosing a toolchain
description: Build the crates with another Rust toolchain than nixpkgs' with the toolchain option of crate2nixConfig.
---

By default, the crates are built with the `rustc` of `buildRustCrateForPkgs`, i.e.
that of your nixpkgs. [`toolchain`](/crate2nix/90_reference/30_options/#toolchain)
chooses another one. Set it where you have your
flake inputs, e.g. with the [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts) or in the
`crate2nixConfig` argument:

```nix
crate2nixConfig.toolchain = {
  file = ./rust-toolchain.toml;
  rustOverlay = inputs.rust-overlay;
};
```

* `file`: the `rust-toolchain.toml`. Without, `rustOverlay` and `fenix` give the latest
  stable toolchain.
* `rustOverlay`: the flake of [rust-overlay](https://github.com/oxalica/rust-overlay).
  You don't need its overlay. If your `pkgs` has the overlay, `file` is enough, also in
  `crate2nix-config.nix`.
* `fenix`: the flake of [fenix](https://github.com/nix-community/fenix), instead of
  `rustOverlay`. For a `file`, it needs the hash of the toolchain in `sha256`, and, if you
  cross-compile, the targets in the file. Write a version there rather than `stable`,
  whose hash changes with each release. fenix reads a `file` with [import from
  derivation](/crate2nix/20_generating/20_auto_generating/); rust-overlay doesn't.
* `package`: any other toolchain, as a function of a package set, e.g.
  `p: p.rust-bin.nightly.latest.default`. It wins over the others. crate2nix calls it with
  the right package set [for
  cross-compilation](/crate2nix/35_toolchains/30_using_a_rust_overlay/#cross-compilation).

The toolchain is put into the `buildRustCrate` in use, nixpkgs' or
[crate2nix's](/crate2nix/30_building/90_build_rust_crate/), as `rustc`, `cargo` and
`clippy`. This also replaces those of a `buildRustCrateForPkgs` that is passed as an
argument. nixpkgs itself keeps its own `rustc`. For the clippy checks, the toolchain needs
the `clippy` component.

`generatedCargoNix` and `appliedCargoNix` run `cargo metadata` before this config is
evaluated: pass them your `cargo` as an argument if nixpkgs' is too old.

To set up the toolchain without this option, see [Custom
toolchains](/crate2nix/35_toolchains/20_custom_toolchains/).
