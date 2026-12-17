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
target](/crate2nix/35_toolchains/30_using_a_rust_overlay/#cross-compilation).
Proc-macros and build dependencies are built for your machine, with the same
derivations as in a regular build. Your crates and their dependencies are built for
musl. The binary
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
        (pkgs.pkgsStatic.callPackage config.crate2nix.cargoNix (
          config.crate2nix.args // { crate2nixConfig = config.crate2nix.config; }
        )).rootCrate.build;
    };
  };
```

Then `nix build .#static`. `crate2nix-config.nix` applies, too. In a workspace, use
`workspaceMembers.<name>.build` instead of `rootCrate.build`.

## The toolchain

* **nixpkgs' `rustc`:** nixpkgs' binary cache has the `rustc` for `pkgsStatic` on
  x86_64-linux. For other targets, e.g. `pkgsCross.aarch64-multiplatform.pkgsStatic`,
  Nix builds `rustc` from source.
* **[`toolchain`](/crate2nix/35_toolchains/10_choosing_a_toolchain/) with
  rust-overlay:** adds the musl standard library by itself.
* **`toolchain` with fenix:** adds the musl standard library by itself, too. With a
  `file`, list the target there, e.g. `targets = ["x86_64-unknown-linux-musl"]`, and
  update `sha256`.

## Another architecture

To build the static binary for another architecture, use that architecture's
`pkgsStatic`, e.g. for aarch64 on x86_64-linux:

```nix
(pkgs.pkgsCross.aarch64-multiplatform.pkgsStatic.callPackage ./Cargo.nix {
  crate2nixConfig = config.crate2nix.config;
}).rootCrate.build
```

With nixpkgs' `rustc`, `pkgsCross.musl64` and `pkgsCross.aarch64-multiplatform-musl`
link dynamically against musl. Toolchains from rust-overlay or fenix link musl targets
statically by default.

## Native libraries

nixpkgs' crate overrides and the `pkgs` of [`crate2nixConfig`
modules](/crate2nix/32_configuring/30_native_dependencies/) are those of
`pkgsStatic` for your crates, so `buildInputs = [ pkgs.openssl ]` links a static
OpenSSL. Proc-macros and build dependencies get the libraries of your machine.

A crate that compiles a bundled C library with the `cc` crate (e.g. `ring`) uses the
musl C compiler of `pkgsStatic`. Where nixpkgs' crate override links nixpkgs' library
instead, e.g. for `libsqlite3-sys`, that library is static, too; to compile the bundled
one, [replace the
override](/crate2nix/32_configuring/30_native_dependencies/#with-crate-overrides).

## Pitfalls

* **A native library of a proc-macro in the link.** `buildRustCrate` passes the
  native search paths of a crate on to all crates that depend on it, also through a
  proc-macro. If a proc-macro links a native library (e.g. SQLite, to check SQL
  while compiling), the binary's link may find the library of your machine before the
  static one, and fail. Keep the search path of that library's crate to itself in the
  build for your machine, and give it to the proc-macro directly, with one more
  config module in the static build:

  ```nix
  (pkgs.pkgsStatic.callPackage ./Cargo.nix {
    crate2nixConfig = [
      config.crate2nix.config
      (
        { pkgs, lib, ... }:
        let
          # The build for your machine: proc-macros and their dependencies.
          forMachine = !pkgs.stdenv.hostPlatform.isStatic;
        in
        {
          crates.libsqlite3-sys.postInstall = lib.optionalString forMachine ": > $lib/lib/link";
          crates.my-macros.extraRustcOpts = lib.optionals forMachine [
            "-L native=${lib.getLib pkgs.sqlite}/lib"
          ];
        }
      )
    ];
  }).rootCrate.build
  ```

* **jemalloc on aarch64.** jemalloc (`tikv-jemalloc-sys`) fixes the page size when it
  is built, and aborts on a kernel with larger pages. aarch64 kernels use 4K, 16K or
  64K pages: `crates.tikv-jemalloc-sys.env.JEMALLOC_SYS_WITH_LG_PAGE = "16";` (64K)
  works on all of them.
