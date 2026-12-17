---
title: Static binaries with musl
description: Build a statically linked Linux binary with musl, e.g. for a small container image or a machine without Nix.
---

A binary linked statically against [musl](https://musl.libc.org/) runs on any Linux
of its architecture, without Nix and without the libraries of the store: in a
`FROM scratch` container image, or copied to another machine.

Call `Cargo.nix` with nixpkgs' `pkgsStatic`, the package set for static musl
binaries of your machine's architecture:

```bash
nix build -f Cargo.nix --arg pkgs '(import <nixpkgs> { }).pkgsStatic' rootCrate.build
file -L result/bin/*   # static-pie linked
```

or in a Nix file:

```nix
(pkgs.pkgsStatic.callPackage ./Cargo.nix { }).rootCrate.build
```

crate2nix treats `pkgsStatic` like any other [cross
target](/crate2nix/35_toolchains/30_using_a_rust_overlay/#cross-compilation):
proc-macros and build dependencies are built for your machine, with the same
derivations as in a regular build, and your crates and their dependencies for musl. The binary
has no references to the store, so its closure is the binary alone.

## With the recommended setup

In the flake of the [recommended
setup](/crate2nix/10_getting_started/10_recommended_setup/), add a package that
calls `Cargo.nix` with the same config, on Linux only:

```nix
perSystem =
  { config, pkgs, lib, ... }:
  {
    crate2nix = {
      # ... as in the recommended setup
    };

    packages = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      static =
        (pkgs.pkgsStatic.callPackage ./Cargo.nix {
          crate2nixConfig = config.crate2nix.config;
        }).rootCrate.build;
    };
  };
```

Then `nix build .#static`. `crate2nix-config.nix` applies, too. In a workspace, use
`workspaceMembers.<name>.build` instead of `rootCrate.build`.

## The toolchain

* **nixpkgs' `rustc`:** nixpkgs' binary cache has its musl compiler for `pkgsStatic`
  on x86_64-linux. For other targets, e.g. `pkgsCross.aarch64-multiplatform.pkgsStatic`,
  Nix builds `rustc` from source.
* **[`toolchain`](/crate2nix/35_toolchains/10_choosing_a_toolchain/) with
  rust-overlay:** adds the musl standard library by itself.
* **`toolchain` with fenix:** list the target in `rust-toolchain.toml`, e.g.
  `targets = ["x86_64-unknown-linux-musl"]`.

## Another architecture

To build the static binary for another architecture, use that architecture's
`pkgsStatic`, e.g. for aarch64 on x86_64-linux:

```nix
(pkgs.pkgsCross.aarch64-multiplatform.pkgsStatic.callPackage ./Cargo.nix {
  crate2nixConfig = config.crate2nix.config;
}).rootCrate.build
```

`pkgsCross.musl64` and `pkgsCross.aarch64-multiplatform-musl` are musl, too, but
link dynamically.

## Native libraries

nixpkgs' crate overrides and the `pkgs` of [`crate2nixConfig`
modules](/crate2nix/32_configuring/30_native_dependencies/) are those of
`pkgsStatic` for your crates, so `buildInputs = [ pkgs.openssl ]` links a static
OpenSSL. Proc-macros and build dependencies get the libraries of your machine.

A crate that bundles a C library (e.g. `libsqlite3-sys` with the feature `bundled`)
compiles it with the musl compiler of `pkgsStatic`, too.

## Pitfalls

* **A native library of a proc-macro in the link.** `buildRustCrate` passes the
  native search paths of a crate on to all crates that depend on it, also through a
  proc-macro. If a proc-macro links a native library (e.g. SQLite, to check SQL
  while compiling), the binary's link may see the library of your machine before the
  static one, and fail. Empty the search paths of that dependency for the build
  platform (`: > $lib/lib/link` in its `postInstall`), and give the proc-macro the
  path with `extraRustcOpts = [ "-L native=..." ]`.
* **jemalloc on aarch64.** jemalloc (`tikv-jemalloc-sys`) fixes the page size when it
  is built, from the build machine, and aborts on a kernel with larger pages. For
  aarch64 kernels with 16K or 64K pages, set
  `crates.tikv-jemalloc-sys.env.JEMALLOC_SYS_WITH_LG_PAGE = "16";`.
