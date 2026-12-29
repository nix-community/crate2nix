---
title: "buildRustCrate fork: design"
description: Why crate2nix has its own variant of nixpkgs' buildRustCrate, what it changes, and how to detect it.
---

A `Cargo.nix` builds each crate either with nixpkgs' `buildRustCrate` or with
crate2nix's copy of it. Which one is used, and how to choose, is described in
[buildRustCrate fork & nixpkgs](/crate2nix/30_building/90_build_rust_crate/).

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

The rules that keep it this way are in the [compatibility
rules](/crate2nix/50_contributing/07_build_rust_crate/#compatibility).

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
| `CARGO_CRATE_NAME` is the name of the target being compiled or documented, as with cargo, also for binaries, integration tests, examples, benchmarks and the build script. An explicitly set value (other than the library's name) is kept for all targets. Before, it wasn't set, and the library's name that crate2nix sets applied to all targets. | [#158](https://github.com/nix-community/crate2nix/issues/158) | – |
| Of the output of a build script, only the lines that start with `cargo:` are installed, and autoconf's `config.log` is emptied. The build log still has all lines. Before, temporary paths and times in them made crates such as `jemalloc-sys` irreproducible. | [#114](https://github.com/nix-community/crate2nix/issues/114) | – |
| Crates with a directory `deps` or `buildDeps` next to their `Cargo.toml` build. Before, linking a dependency without a dynamic library also created a link of that name there, which failed for a directory and replaced a file. | – | – |

### Performance

These don't change the interface.

| Improvement | crate2nix | nixpkgs |
| :-- | :-- | :-- |
| Evaluation: the transitive dependencies are deduplicated in O(n log n) instead of quadratic time, which matters for large crate graphs. The derivations stay the same. | [#576](https://github.com/nix-community/crate2nix/pull/576) | [#602526](https://github.com/NixOS/nixpkgs/pull/602526) (open) |
| Builds: the libraries and linker flags of the transitive dependencies are linked with a few processes instead of up to four for each dependency. For a crate with 795 dependencies, that takes 0.07 s instead of 3.4 s, and saves more on a busy machine. | – | – |
| Builds: integration tests compile in parallel, if `testKinds` is set. crate2nix does that for `runTests` with only some kinds of tests, e.g. `[ "integration" ]`, not for `runTests = true` or the checks. | [#609](https://github.com/nix-community/crate2nix/pull/609), [#611](https://github.com/nix-community/crate2nix/pull/611) | – |

### Extensions of the interface

New arguments, all off by default. crate2nix sets most of them for you.

| Argument | Meaning | Used for | crate2nix | nixpkgs |
| :-- | :-- | :-- | :-- | :-- |
| `buildDoctests` | With `buildTests`, adds an output `doctest` with a `run-doctests` program. | `runTests = [ "doc" ]`, `checks.doctests` | [#569](https://github.com/nix-community/crate2nix/pull/569) | – |
| `testKinds` | With `buildTests`, builds only the tests of these kinds (`"lib"`, `"bin"`, `"test"`) and what they need. | `runTests` with [some kinds of tests](/crate2nix/37_testing/20_tests/#only-some-kinds-of-tests) | [#608](https://github.com/nix-community/crate2nix/pull/608) | related: [#221440](https://github.com/NixOS/nixpkgs/pull/221440) (open, by others), build kinds |
| `checkOnly` | Only checks the crate's targets (`--emit=metadata`), like `cargo check`. The output can't be depended on or run. | `checks.clippy` | [#617](https://github.com/nix-community/crate2nix/pull/617) | – |
| `buildTargets`, with the crate attributes `crateExamples` and `crateBenches` | Builds the examples (`"examples"`) and benchmarks (`"benches"`) into `examples/` and `benches/`, with the dev-dependencies, besides the library (and with `"bins"` the binaries). | [`examplesBuild`, `benchesBuild`](/crate2nix/37_testing/40_examples_and_benches/), `checks.examples`, `checks.benches` | [#284](https://github.com/nix-community/crate2nix/issues/284) | related: [#221440](https://github.com/NixOS/nixpkgs/pull/221440) (open, by others), build kinds |
| `testsWithoutHarness` | With `buildTests`, compiles these files in `tests/` as programs with a `main` function of their own, like cargo with `harness = false`, instead of with libtest's harness. | all test builds, see [Tests without libtest's harness](/crate2nix/37_testing/20_tests/#tests-without-libtests-harness) | – | – |
| `rustdocOf` | A build of the same crate: instead of compiling the crate, installs a `run-rustdoc` program that documents it with rustdoc like `cargo doc`, reusing the build script's output and library of that build. | [API docs](/crate2nix/30_building/50_api_docs/): `doc`, `docWithDependencies`, `checks.docs` | [#115](https://github.com/nix-community/crate2nix/issues/115) | – |
| `targetCfgFromRustc`, and `defaultTargetCfgFromRustc` in `.override` | [Target atomics and features](/crate2nix/30_building/90_build_rust_crate/#build-scripts-target-atomics-and-features) for build scripts. | you set it | [#572](https://github.com/nix-community/crate2nix/pull/572) | – |

The arguments are documented in
[`vendored/default.nix`](https://github.com/nix-community/crate2nix/blob/master/nix/build-rust-crate/vendored/default.nix).
The function and its derivations also carry a [marker](#detecting-crate2nixs-buildrustcrate).

What you can notice of these when you switch builders is listed in [What changes
when you switch](/crate2nix/30_building/90_build_rust_crate/#what-changes-when-you-switch).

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
