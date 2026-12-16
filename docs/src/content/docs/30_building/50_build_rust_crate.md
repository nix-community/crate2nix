---
title: crate2nix's buildRustCrate
description: crate2nix's variant of nixpkgs' buildRustCrate and how to use it.
---

A `Cargo.nix` builds each crate with a `buildRustCrate` function. By default,
that is [nixpkgs'
`buildRustCrate`](https://github.com/NixOS/nixpkgs/tree/master/pkgs/build-support/rust/build-rust-crate),
`pkgs.buildRustCrate`.

crate2nix also ships its own variant of it. crate2nix features that need
changes to `buildRustCrate` are only available with crate2nix's
`buildRustCrate`, so that they don't have to wait for a nixpkgs release:

* [doctests](/crate2nix/30_building/40_tests/#doctests) (`"doc"` in
  `runTests`, and the `doctests` check of
  [crate2nixConfig](/crate2nix/30_building/36_crate2nix_config/#checks-in-a-flake)).
* The `clippy` and `clippyTests` checks of crate2nixConfig, which need
  `useClippy` to lint the binaries, too, and `checkOnly` to check the crate
  (and its test targets) like `cargo clippy`, without code generation.
* [`CARGO_CFG_TARGET_HAS_ATOMIC` and `CARGO_CFG_TARGET_FEATURE` for build
  scripts](#build-scripts-target-atomics-and-features), opt-in.
* Test builds of only the [selected kinds of
  tests](/crate2nix/30_building/40_tests/#choosing-which-tests-run) for
  `runTests`.

## How it relates to nixpkgs' buildRustCrate

crate2nix's `buildRustCrate` is a copy of nixpkgs' `buildRustCrate` from a
pinned nixpkgs revision, plus a small series of patches. The patches are meant
to be proposed back to nixpkgs. So far, the patches only change builds with
arguments that are off by default (they add `buildDoctests`,
`targetCfgFromRustc`, `testKinds` and `checkOnly` and make `useClippy` also
check the binaries) and, like cargo, pass the build script metadata of crates with a
`links` key that differs from their name to their dependents under the `links`
name, too.
And the `-C metadata` hash of each crate (also part of its library file
names) is computed like cargo's: independent of the order of the
dependencies and features, and with what else changes the compiled library
in it, so that two builds of a crate that can end up in one closure (e.g.
one for a proc-macro's dependencies with `buildPlatform` settings and one
for the target) don't get the same hash: the source, the codegen flags
(`release`, `codegenUnits`, `extraRustcOpts`, `extraRustcOptsForBuildRs`),
`build`, `edition`, `links`, the build inputs, the hooks, the patches, the
environment variables and the other attributes the crate sets (path values
by their store path). Lint flags and `capLints` aren't in it, nor what comes
from the package set (stdenv), the same for both copies in a native build.
Only the arguments of `buildRustCrate`, the crate's attributes and crate
overrides count: changes made with `.overrideAttrs` of the derivation aren't
in the hash, which is computed before them.
This changes the derivations of all crates.
The binaries and integration tests of a proc-macro package can use its macro,
which fails with nixpkgs' `buildRustCrate` (`extern location for … does not
exist: ….rlib`).
Otherwise it builds the same derivations as `pkgs.buildRustCrate` of that
nixpkgs revision.
With another nixpkgs version, its derivations can differ from that version's
`pkgs.buildRustCrate`. It needs a recent nixpkgs; it is tested with
the nixpkgs of crate2nix's `flake.lock`.

It is a drop-in replacement: it accepts exactly the arguments of
`pkgs.buildRustCrate` with the same behaviour, except for the bug fixes of its
patches (see above), and supports `.override` with the
same arguments (e.g. `rustc`, `cargo`, `defaultCrateOverrides`). It uses the
toolchain (`rustc`, `cargo`) and `defaultCrateOverrides` of the `pkgs` that it
is called with, like `pkgs.buildRustCrate`.

The rule is:

> Everything works with both nixpkgs' and crate2nix's `buildRustCrate`.
> Features that need crate2nix's `buildRustCrate` fail with a clear error under
> `pkgs.buildRustCrate`.

One exception: `pkgs.buildRustCrate` silently ignores the crate attribute
[`targetCfgFromRustc`](#build-scripts-target-atomics-and-features): the
build scripts then get no values from rustc.

The vendored code, its upstream revision and the patches are in
[`nix/build-rust-crate`](https://github.com/nix-community/crate2nix/tree/master/nix/build-rust-crate).

## Opt-in for now

A generated `Cargo.nix` (from `crate2nix generate` or `generatedCargoNix`) and
[`appliedCargoNix`](/crate2nix/20_generating/20_auto_generating/) use
`pkgs.buildRustCrate` by default. Opt in to crate2nix's `buildRustCrate` as
shown below.

`appliedCargoNix` may switch to crate2nix's `buildRustCrate` by default in a
later release. The generated `Cargo.nix` keeps defaulting to
`pkgs.buildRustCrate`.

## Using it with a `Cargo.nix`

Pass crate2nix's `buildRustCrateForPkgs` to the `Cargo.nix`. It is available
as

* `crate2nix.tools.${system}.buildRustCrateForPkgs` or
  `crate2nix.lib.buildRustCrateForPkgs` from the crate2nix flake,
* `buildRustCrateForPkgs` in `tools.nix`.

In a flake:

```nix
# `crate2nix` is the crate2nix flake input.
cargoNix = import ./Cargo.nix {
  inherit pkgs;
  buildRustCrateForPkgs = crate2nix.lib.buildRustCrateForPkgs;
};
```

Without flakes, with `crate2nix` pointing to the root of the crate2nix sources:

```nix
let
  crate2nixTools = pkgs.callPackage "${crate2nix}/tools.nix" { };
  cargoNix = import ./Cargo.nix {
    inherit pkgs;
    inherit (crate2nixTools) buildRustCrateForPkgs;
  };
in
cargoNix.rootCrate.build
```

`buildRustCrateForPkgs pkgs` returns the `buildRustCrate` function for `pkgs`,
so you can customize it like `pkgs.buildRustCrate`, e.g. with a different
toolchain or crate overrides:

```nix
cargoNix = import ./Cargo.nix {
  inherit pkgs;
  buildRustCrateForPkgs = pkgs:
    (crate2nix.lib.buildRustCrateForPkgs pkgs).override {
      rustc = pkgs.rust-bin.stable.latest.default;
      cargo = pkgs.rust-bin.stable.latest.default;
      defaultCrateOverrides = pkgs.defaultCrateOverrides // {
        funky-things = attrs: { buildInputs = [ pkgs.openssl ]; };
      };
    };
};
```

## Using it with appliedCargoNix

Pass `buildRustCrateForPkgs` to `appliedCargoNix`:

```nix
cargoNix = crate2nix.tools.${system}.appliedCargoNix {
  name = "my-crate";
  src = ./.;
  buildRustCrateForPkgs = crate2nix.lib.buildRustCrateForPkgs;
};
```

## Build scripts: target atomics and features

Cargo tells build scripts the atomic widths and the features of the target in
`CARGO_CFG_TARGET_HAS_ATOMIC` (e.g. `16,32,64,8,ptr`) and
`CARGO_CFG_TARGET_FEATURE` (e.g. `fxsr,sse,sse2`). `pkgs.buildRustCrate`
doesn't set them, so a build script that reads them, e.g. to pick a fallback
for a target without atomics, sees a target without any.

crate2nix's `buildRustCrate` sets them like cargo with `targetCfgFromRustc`:
from `rustc --print cfg` for the target, with the crate's `extraRustcOpts` (so
`-C target-feature=...`, e.g. from `targetFeatures` or `.cargo/config.toml`
rustflags, is included). It is off by default, since it changes the
derivations of all crates, which then can't be substituted from
cache.nixos.org. Turn it on for all crates:

```nix
cargoNix = import ./Cargo.nix {
  inherit pkgs;
  buildRustCrateForPkgs = pkgs:
    (crate2nix.lib.buildRustCrateForPkgs pkgs).override {
      defaultTargetCfgFromRustc = true;
    };
};
```

or only for the crates whose build scripts need them, with a
[crate override](/crate2nix/30_building/30_crateoverrides/):
`wgpu-hal = attrs: { targetCfgFromRustc = true; };`.

Notes:

* Like cargo, it sets each variable only when rustc reports values for it and
  unsets it otherwise. So the values that a crate override exports, e.g. in
  `preConfigure`, never reach the build script: drop such workarounds when
  turning it on.
* It needs rustc 1.74 or later (`rustc --print cfg=<file>`).
* With `pkgs.buildRustCrate`, the crate attribute `targetCfgFromRustc` is
  silently ignored (the exception to the rule above);
  `.override { defaultTargetCfgFromRustc = true; }` is an error.
* The values come from rustc, while `Cargo.nix` selects dependencies under
  `cfg(target_has_atomic = ...)` and `cfg(target_feature = ...)` with its own
  approximation of the atomic widths and only the features in
  `targetFeatures`. For unusual targets, the two can differ: then correct
  `Cargo.nix` with `extraTargetFlags.has_atomic` or `targetFeatures`.

## Detecting crate2nix's buildRustCrate

crate2nix's `buildRustCrate` function, and the derivations that it builds,
carry a `crate2nix` attribute, e.g.

```nix
{ builder = "crate2nix"; upstreamRev = "<nixpkgs revision>"; features = [ "doctests" ]; }
```

`features` lists the crate2nix-specific features that it supports. The helpers
`isCrate2nixBuildRustCrate`, `supportsFeature` and `requireFeature` in
`tools.nix`'s `buildRustCrateLib` check for them.

The attribute on the function is kept by `.override`, but not if you wrap the
function in your own function. On a derivation, a crate override that sets
`passthru` replaces it.
