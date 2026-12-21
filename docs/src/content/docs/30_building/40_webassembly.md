---
title: WebAssembly and wasm-bindgen
description: Build crates for wasm32-unknown-unknown and make JavaScript bindings with wasm-bindgen, in place of wasm-pack.
---

`wasm-pack build` runs `cargo build --target wasm32-unknown-unknown` and then
the `wasm-bindgen` command line on the `.wasm`. In a Nix build, cargo would
fetch the dependencies itself, so with crate2nix you do the two steps
yourself: the `Cargo.nix` builds every crate for wasm, crate by crate, and
`wasm-bindgen` makes the JavaScript bindings from the result.

The [wasm_bindgen sample project](https://github.com/nix-community/crate2nix/tree/master/sample_projects/wasm_bindgen)
is a complete example, tested in crate2nix's CI.

## Building the crates for wasm

nixpkgs' `pkgsCross.wasm32-unknown-none` is the platform for the rustc
target `wasm32-unknown-unknown`, and nixpkgs' rustc has its standard library,
so no compiler needs to be built. Build scripts and proc macros build for
your machine, as in any cross build.

```nix
let
  # `crate2nix` is the crate2nix flake input.
  wasmPkgs = pkgs.pkgsCross.wasm32-unknown-none;
  cargoNix = wasmPkgs.callPackage ./Cargo.nix {
    buildRustCrateForPkgs = p:
      (crate2nix.lib.buildRustCrateForPkgs p).override ({
        defaultTargetCfgFromRustc = true;
      } // pkgs.lib.optionalAttrs p.stdenv.hostPlatform.isWasm {
        # rustc links wasm with its own rust-lld: no C compiler for wasm.
        stdenv = p.stdenvNoCC;
      });
  };
in
cargoNix.rootCrate.build
```

* [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/)
  with `defaultTargetCfgFromRustc` tells build scripts the target's atomics
  and features, as cargo does
  ([details](/crate2nix/30_building/90_build_rust_crate/#build-scripts-target-atomics-and-features)).
  wasm-bindgen needs it: without it, its build script doesn't see the
  target's `reference-types`, and the command line later fails with
  ``failed to find intrinsics to enable `clone_ref` function``.
* `stdenvNoCC` keeps nixpkgs from building a C compiler for wasm. Crates that
  compile C code for the target (with the `cc` crate) need one: leave it out
  for those.

A library with `crate-type = ["cdylib"]` ends up in the `lib` output, named
with its metadata hash: `lib/<name>-<hash>.wasm`. A binary is in
`bin/<name>.wasm`.

## Making the bindings

The `wasm-bindgen` command line must be exactly the version of the
`wasm-bindgen` crate in `Cargo.lock`. nixpkgs has several, e.g.
`wasm-bindgen-cli_0_2_130`; pin the crate with `=` in `Cargo.toml`, so that
`cargo update` doesn't move it away from the command line.

```nix
pkgs.runCommand "hello_wasm"
  { nativeBuildInputs = [ pkgs.wasm-bindgen-cli_0_2_130 ]; }
  ''
    wasm-bindgen --target web --out-name hello_wasm --out-dir $out \
      ${cargoNix.rootCrate.build.lib}/lib/hello_wasm-*.wasm
  ''
```

`--target web` gives an ES module for a page, `bundler` one for bundlers such
as webpack or Vite, `nodejs` one for Node.js. To make the `.wasm` smaller, run
`wasm-opt` from `pkgs.binaryen` on the result, as `wasm-pack` does. For an
npm package, write the `package.json` yourself: that part of `wasm-pack` has
no equivalent here.
