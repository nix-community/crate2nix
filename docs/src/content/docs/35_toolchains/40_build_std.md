---
title: Building the standard library from source
description: Build Rust's library workspace with crate2nix and give target crates a custom sysroot.
---

To rebuild `std` with your own flags, use the library workspace that ships
with your compiler. Nix can generate its crate graph directly from `rust-src`
and build it with crate2nix. Only your application's usual `Cargo.nix` needs
to be in your project.

Use [`crate2nixConfig.toolchain.package`](/crate2nix/35_toolchains/10_choosing_a_toolchain/)
for both builds and pass the new sysroot to
[`allCrates.targetPlatform.extraRustcOpts`](/crate2nix/32_configuring/40_build_platform_crates/#settings-for-the-crates-of-the-target).
Build scripts, proc-macros and their dependencies keep the compiler's
original standard library, even for a native build.

:::caution[Scope]
This recipe was tested with Rust 1.100.1 on `aarch64-apple-darwin` and
crate2nix 0.16 development sources. It uses unstable compiler flags and
depends on the layout of `rust-src` and nixpkgs' `buildRustCrate`.
Cross-compilation and bare-metal targets are untested.
:::

## Use one toolchain for generation and compilation

With [rust-overlay](/crate2nix/35_toolchains/30_using_a_rust_overlay/) in
`pkgs`, call the `build.nix` below from your flake like this:

```nix
import ./build.nix {
  inherit pkgs;
  tools = import "${inputs.crate2nix}/tools.nix" { inherit pkgs; };
}
```

Use the compiler and the separate `rust-src` component from the same
release. This gives Cargo the original directory tree, even when a combined
toolchain would symlink individual files. Like [building fetched sources](/crate2nix/40_external_sources/10_building_fetched_sources/),
this uses [import from derivation](/crate2nix/20_generating/20_auto_generating/).

## Build and use the sysroot

Save this as `build.nix` next to the application's `Cargo.nix`.

```nix
{ pkgs, tools }:
let
  release = pkgs.rust-bin.stable."1.100.1";
  rust = release.default;
  library = "${release.rust-src}/lib/rustlib/src/rust/library";
  target = pkgs.stdenv.hostPlatform.rust.rustcTarget;
  toolchain.package = _: rust;
  workspace = tools.appliedCargoNix {
    name = "rust-std";
    embedLib = false;
    src = library;
    cargo = rust;
    generateEnv.RUSTC_BOOTSTRAP = "1";
    rootFeatures = [ "default" "backtrace" ];
    crate2nixConfig = {
      inherit toolchain;
      cargoProfile = "release";
      allCrates.env.RUSTC_BOOTSTRAP = "1";
      allCrates.targetPlatform.extraRustcOpts = [
        "-Zforce-unstable-if-unmarked"
        # Add flags for the standard library here.
      ];

      localCrates.src = library;
      localCrates.workspaceMember = true;
    };
  };

  # Rust's sysroot package groups the libraries as dependencies.
  libs = workspace.workspaceMembers.sysroot.build.completeDeps;
  sysroot = pkgs.runCommand "rust-sysroot" {} ''
    dest=$out/lib/rustlib/${target}/lib
    mkdir -p "$dest"
    for dep in ${toString libs}; do
      ln -s "$dep"/lib/*.rlib "$dest/"
    done
  '';

  app = import ./Cargo.nix {
    inherit pkgs;
    crate2nixConfig = {
      inherit toolchain;
      allCrates.targetPlatform.extraRustcOpts = [ "--sysroot=${sysroot}" ];
    };
  };
in
app.rootCrate.build
```

`appliedCargoNix` runs Cargo before it evaluates `crate2nixConfig`. The
`cargo` and `generateEnv` arguments let it read Rust's unstable manifests.
The `toolchain` and `allCrates.env` settings apply when compiling the
library crates. The application only needs the toolchain and the sysroot.

Giving each local crate [the whole workspace as its source](/crate2nix/32_configuring/50_source_filtering/#recipe-crates-that-read-files-outside-of-their-directory)
keeps the relative paths in `core` and the build script of `compiler_builtins`
working. `workspaceMember = true` selects each crate's directory from the
generated metadata, including `compiler-builtins/compiler-builtins`.

The `sysroot` package pulls in `std`, the panic runtimes, `proc_macro` and
`test` through its dependencies. The directory of symlinks gives rustc the
layout it expects for static Rust libraries. To check the result, look for
`--sysroot=…-rust-sysroot` on the application's rustc command in the build
log. Its `build.rs` command should omit that flag.

## Differences from Cargo's `-Z build-std`

* crate2nix doesn't read `[unstable].build-std` or `build-std-features` to
  generate this graph. Choose features on Rust's workspace separately.
* The two builds have separate profiles. Keep settings such as panic strategy,
  target features and bitcode compatible. The recipe assumes a target with
  an existing Rust toolchain and a working native linker.
* For a target without `std`, the `sysroot` package pulls in too much.
  A `core` + `alloc` recipe would need to include `alloc` itself as well as
  its dependencies (including `core` and `compiler_builtins`) and select
  the required builtins for the target.

See [issue #161](https://github.com/nix-community/crate2nix/issues/161)
for discussion of built-in support.
