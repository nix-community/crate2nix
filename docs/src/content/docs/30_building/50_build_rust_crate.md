---
title: buildRustCrate fork & nixpkgs
description: Why crate2nix has its own variant of nixpkgs' buildRustCrate, what it changes, and how to use it or not.
---

A `Cargo.nix` builds each crate with a `buildRustCrate` function. There are two:

* [nixpkgs'
  `buildRustCrate`](https://github.com/NixOS/nixpkgs/tree/master/pkgs/build-support/rust/build-rust-crate),
  `pkgs.buildRustCrate`: the default.
* crate2nix's `buildRustCrate`: a copy of it from a pinned nixpkgs revision plus
  [a small series of patches](https://github.com/nix-community/crate2nix/tree/master/nix/build-rust-crate/patches).
  You opt in, see [When is it used?](#when-is-it-used)

## Why a fork?

crate2nix and `buildRustCrate` are closely coupled: many crate2nix features and
bug fixes need a change on both sides. With nixpkgs' `buildRustCrate` alone,
such a feature has to wait until the nixpkgs change is reviewed and released and
you have updated nixpkgs. With our own copy, both sides change together.

The fork is meant to stay small and to shrink:

* The patches only add things and fix bugs, so it is a drop-in replacement.
* Each patch is kept separate and close to nixpkgs' code style, so that it can be
  proposed to nixpkgs. The [tables below](#what-we-changed) link to the nixpkgs
  pull requests that exist. A patch goes away when nixpkgs has the change.
* crate2nix keeps working with nixpkgs' `buildRustCrate`, and is tested with it.

## When is it used?

* **With [`baseConfig = "0.16"`](/crate2nix/30_building/36_crate2nix_config/#base-configs-baseconfig)**,
  if your `Cargo.nix` is generated with [`--no-embed-lib`](/crate2nix/30_building/36_crate2nix_config/#shipped-with-crate2nix-or-embedded).
  A `Cargo.nix` that embeds crate2nix's library, the default of `crate2nix generate`,
  doesn't contain the fork and keeps using `pkgs.buildRustCrate`.
* **If you [pass it](#using-it)**, with any `Cargo.nix`.

Otherwise, crates are built with `pkgs.buildRustCrate`. To keep that with the base
config, set it in `crate2nix-config.nix`:

```nix
{
  baseConfig = "0.16";
  buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;
}
```

You need it for:

* [doctests](/crate2nix/30_building/40_tests/#doctests) (`"doc"` in `runTests`, and
  the `doctests` check of
  [crate2nixConfig](/crate2nix/30_building/36_crate2nix_config/#checks-in-a-flake)),
* the [`clippy` and `clippyTests` checks](/crate2nix/30_building/50_checks/#clippy),
* [`CARGO_CFG_TARGET_HAS_ATOMIC` and `CARGO_CFG_TARGET_FEATURE` in build
  scripts](#build-scripts-target-atomics-and-features).

Under nixpkgs' `buildRustCrate`, these fail with an error that says so. The
exception is the crate attribute `targetCfgFromRustc`, which it silently ignores.

You should also use it if

* your settings build a crate twice in different ways, e.g. [`buildPlatform` or
  `targetPlatform`](/crate2nix/30_building/36_crate2nix_config/#settings-for-the-crates-that-run-during-the-build)
  settings or a profile's `build-override`: with nixpkgs', `rustc` can fail or pick
  the wrong copy,
* a proc-macro package has binaries or integration tests that use its macro,
* you hit another of the [bugs fixed below](#bug-fixes).

`runTests` with a [list of kinds](/crate2nix/30_building/40_tests/#choosing-which-tests-run)
works with both, but only crate2nix's then builds just the selected tests.
Everything else works with both.

It needs **nixpkgs 26.11 or later** (older ones lack `rust.platform.env`), and is
tested with the nixpkgs in crate2nix's
[`flake.lock`](https://github.com/nix-community/crate2nix/blob/master/flake.lock).

## Using it

Pass crate2nix's `buildRustCrateForPkgs` to the `Cargo.nix`. It is available
as

* `crate2nix.lib.buildRustCrateForPkgs` or
  `crate2nix.tools.${system}.buildRustCrateForPkgs` from the crate2nix flake,
* `buildRustCrateForPkgs` in `tools.nix`.

In a flake:

```nix
# `crate2nix` is the crate2nix flake input.
cargoNix = import ./Cargo.nix {
  inherit pkgs;
  buildRustCrateForPkgs = crate2nix.lib.buildRustCrateForPkgs;
};
```

With `appliedCargoNix`:

```nix
cargoNix = crate2nix.tools.${system}.appliedCargoNix {
  name = "my-crate";
  src = ./.;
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

With the [flake-parts module](/crate2nix/30_building/36_crate2nix_config/#with-flake-parts):

```nix
perSystem.crate2nix.args.buildRustCrateForPkgs = inputs.crate2nix.lib.buildRustCrateForPkgs;
```

`buildRustCrateForPkgs` is also an option of
[`crate2nix-config.nix`](/crate2nix/30_building/36_crate2nix_config/#settings-of-the-whole-build),
which applies to every import of the `Cargo.nix`. That file doesn't get the inputs
of your flake, so it has to fetch crate2nix itself.

### Overriding its arguments

`buildRustCrateForPkgs pkgs` returns the `buildRustCrate` function for `pkgs`. It
has the same `.override` as `pkgs.buildRustCrate`, e.g. for crate overrides:

```nix
cargoNix = import ./Cargo.nix {
  inherit pkgs;
  buildRustCrateForPkgs = pkgs:
    (crate2nix.lib.buildRustCrateForPkgs pkgs).override {
      defaultCrateOverrides = pkgs.defaultCrateOverrides // {
        funky-things = attrs: { buildInputs = [ pkgs.openssl ]; };
      };
    };
};
```

Unless you override them, it uses the `rustc`, `cargo`, `clippy` and
`defaultCrateOverrides` of the `pkgs` it is called with, like
`pkgs.buildRustCrate`. For another
[toolchain](/crate2nix/35_toolchains/20_using_a_rust_overlay/), override `rustc`,
`cargo` and, for the clippy checks, `clippy` together.

### Not using it

Leave `buildRustCrateForPkgs` out, or, where a `crate2nix-config.nix` sets it, go
back to nixpkgs' with the argument, which wins over the config:

```nix
cargoNix = import ./Cargo.nix {
  inherit pkgs;
  buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;
};
```

The patches can't be turned off one by one. To try a `buildRustCrate` of your own,
e.g. from a nixpkgs checkout, pass a function that returns it in the same way:

```nix
buildRustCrateForPkgs = pkgs:
  pkgs.callPackage ../nixpkgs/pkgs/build-support/rust/build-rust-crate { };
```

## What we changed

Compared to nixpkgs' `buildRustCrate` at the [pinned
revision](https://github.com/nix-community/crate2nix/blob/master/nix/build-rust-crate/upstream.json).
"nixpkgs" links to related pull requests there; "–" means that we have not proposed
the patch yet. Help with that is welcome!

### Bug fixes

| Fix | crate2nix | nixpkgs |
| :-- | :-- | :-- |
| `useClippy` also lints the binaries. Before, only the library was compiled with `clippy-driver`. | [#571](https://github.com/nix-community/crate2nix/pull/571) | – |
| The metadata of a build script also reaches dependents as `DEP_<LINKS>_<KEY>`, named after the crate's `links` key as with cargo, not only after the crate's name. | [#573](https://github.com/nix-community/crate2nix/pull/573) | [#563186](https://github.com/NixOS/nixpkgs/pull/563186) (open, by others): uses *only* the `links` name |
| The `-C metadata` hash doesn't depend on the order of dependencies and features, and also covers the source, codegen flags, build inputs, hooks, patches, environment variables and other attributes of the crate (but not lint flags, nor what comes from the package set, e.g. stdenv; see [the patch](https://github.com/nix-community/crate2nix/blob/master/nix/build-rust-crate/patches/0009-metadata-hash.patch)). Before, two different builds of a crate in one closure could get the same library file name, and `rustc` failed (E0460, E0464) or picked the wrong one. | [#613](https://github.com/nix-community/crate2nix/pull/613) | – |
| The binaries and integration tests of a proc-macro package can use its macro. Before: `extern location for … does not exist: ….rlib`. | [#651](https://github.com/nix-community/crate2nix/issues/651), [#652](https://github.com/nix-community/crate2nix/pull/652) | – |

### Performance

These don't change the interface.

| Improvement | crate2nix | nixpkgs |
| :-- | :-- | :-- |
| Evaluation: the transitive dependencies are deduplicated in O(n log n) instead of quadratic time, which matters for large crate graphs. The derivations stay the same. | [#576](https://github.com/nix-community/crate2nix/pull/576) | [#602526](https://github.com/NixOS/nixpkgs/pull/602526) (open) |
| Builds: integration tests compile in parallel, if `testKinds` is set. crate2nix does that for `runTests` with only some kinds of tests, e.g. `[ "tests" ]`, not for `runTests = true` or the checks. | [#609](https://github.com/nix-community/crate2nix/pull/609), [#611](https://github.com/nix-community/crate2nix/pull/611) | – |

### Extensions of the interface

New arguments, all off by default. crate2nix sets most of them for you.

| Argument | Meaning | Used for | crate2nix | nixpkgs |
| :-- | :-- | :-- | :-- | :-- |
| `buildDoctests` | With `buildTests`, adds an output `doctest` with a `run-doctests` program. | `runTests = [ "doc" ]`, `checks.doctests` | [#569](https://github.com/nix-community/crate2nix/pull/569) | – |
| `testKinds` | With `buildTests`, builds only the tests of these kinds (`"lib"`, `"bin"`, `"test"`) and what they need. | `runTests` with [some kinds of tests](/crate2nix/30_building/40_tests/#choosing-which-tests-run) | [#608](https://github.com/nix-community/crate2nix/pull/608) | related: [#221440](https://github.com/NixOS/nixpkgs/pull/221440) (open, by others), build kinds |
| `checkOnly` | Only checks the crate's targets (`--emit=metadata`), like `cargo check`. The output can't be depended on or run. | `checks.clippy` | [#617](https://github.com/nix-community/crate2nix/pull/617) | – |
| `targetCfgFromRustc`, and `defaultTargetCfgFromRustc` in `.override` | [Target atomics and features](#build-scripts-target-atomics-and-features) for build scripts. | you set it | [#572](https://github.com/nix-community/crate2nix/pull/572) | – |

The arguments are documented in
[`vendored/default.nix`](https://github.com/nix-community/crate2nix/blob/master/nix/build-rust-crate/vendored/default.nix).
The function and its derivations also carry a [marker](#detecting-crate2nixs-buildrustcrate).

### Different behavior of existing arguments

It accepts all arguments of `pkgs.buildRustCrate` with the same meaning. The
differences that you can notice are consequences of the fixes above:

* **All crates rebuild once** when you switch, since the metadata hash is part of
  every crate. Libraries get other file names, too.
* **`useClippy`** also checks the binaries and their tests, so a build that denies
  warnings can fail that passed with nixpkgs'.
* **`links`**: dependents see *additional* `DEP_<LINKS>_*` variables if the key
  differs from the crate's name without a `-sys` suffix. Keys that don't give a
  shell variable name, e.g. `glib-2.0`, are skipped. A variable that is already set, e.g. by a crate
  override, is kept. The variables named after the crate stay as they are.
* **`passthru`**: every derivation has a `crate2nix` attribute, the
  [marker](#detecting-crate2nixs-buildrustcrate).
* **The nixpkgs revision is pinned**: changes to `buildRustCrate` in your nixpkgs
  (also your own patches or overlays of `pkgs.buildRustCrate`) have no effect on it.

As with nixpkgs', `.overrideAttrs` on a built crate doesn't change its metadata
hash. Use crate attributes or crate overrides if two variants of a crate can meet
in one closure.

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
  silently ignored;
  `.override { defaultTargetCfgFromRustc = true; }` is an error.
* The values come from rustc, while `Cargo.nix` selects dependencies under
  `cfg(target_has_atomic = ...)` and `cfg(target_feature = ...)` with its own
  approximation of the atomic widths and only the features in
  `targetFeatures`. For unusual targets, the two can differ: then correct
  `Cargo.nix` with `extraTargetFlags.has_atomic` or `targetFeatures`.

## Known limitations

Both `buildRustCrate` functions have these:

* **`CARGO_CRATE_NAME`** is the name of the library (with `-` replaced by `_`)
  for all targets of a package. cargo sets it per target: e.g.
  `build_script_build` for the build script, and the binary's name for a
  binary. `buildRustCrate` compiles all targets of a package in one derivation
  and has no way to set environment variables per `rustc` call, so the value is only
  right for the library and for binaries named like the package (the default
  binary). See [#158](https://github.com/nix-community/crate2nix/issues/158).
* **Only the crate's own source** is available during its build, not e.g.
  other directories of the workspace. See [Known
  Restrictions](/crate2nix/90_reference/20_known_restrictions/) for a workaround.
* **Examples and benchmarks** are [not built](/crate2nix/30_building/45_examples_and_benches/).

Pull requests that improve nixpkgs' `buildRustCrate` help all its users, also
those of crate2nix. We pick up what is merged there with the next update of the
pinned revision.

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

## Maintaining the fork

The vendored code, the pinned revision, the patches and how to update them are
described in
[`nix/build-rust-crate/README.md`](https://github.com/nix-community/crate2nix/blob/master/nix/build-rust-crate/README.md).
