---
title: buildRustCrate
description: Compatibility rules for changes to crate2nix's buildRustCrate, and where to make them.
---

crate2nix's variant of nixpkgs' `buildRustCrate` lives in
[`nix/build-rust-crate`](https://github.com/nix-community/crate2nix/tree/master/nix/build-rust-crate).
See [its design](/crate2nix/70_design/30_build_rust_crate/) for why it exists and what it changes.

## Compatibility

Users switch between the two builders, so every change must keep these rules:

* **Drop-in.** crate2nix's `buildRustCrate` accepts all arguments of nixpkgs'
  `buildRustCrate` (at the vendored revision) with the same behavior, except for
  the bug fixes in `patches/`, so that `buildRustCrateForPkgs pkgs` can replace
  `pkgs.buildRustCrate`. Patches may only add things and fix bugs. New arguments
  are off by default.
* **Opt-in.** The generated `Cargo.nix` and `appliedCargoNix` default to
  `pkgs.buildRustCrate`. Users opt in with the base config `"0.16"`, if the
  `Cargo.nix` doesn't embed crate2nix's library (an embedded one doesn't contain
  the fork), or by passing `buildRustCrateForPkgs`.
* **Both builders work.** Everything works with both builders, except features
  that need crate2nix's `buildRustCrate`: those fail with a clear error under
  `pkgs.buildRustCrate`. Such a feature adds its name to `marker.features` in
  `default.nix` and checks for it with `requireFeature` (or `supportsFeature`
  to fall back gracefully). The `Cargo.nix` library can't import these: it uses
  `requireBuildRustCrateFeature` and `buildRustCrateSupports` instead. See
  [detecting crate2nix's
  buildRustCrate](/crate2nix/70_design/30_build_rust_crate/#detecting-crate2nixs-buildrustcrate).
  The tests of the sample projects keep running with `pkgs.buildRustCrate`, and a
  selection of them also runs with crate2nix's (`*_crate2nixBuildRustCrate`).
* **Upstreamable.** Keep `vendored/` as close to upstream as possible: one patch
  per feature, each with a description and its upstream status (e.g. a link to
  the nixpkgs pull request). List it in the [tables of
  changes](/crate2nix/70_design/30_build_rust_crate/#what-we-changed), too, with the same status. Keep the
  nixpkgs code style (`nixfmt`), and don't run crate2nix's formatter
  (`nixpkgs-fmt`) on `vendored/`. The formatting commands in `run_tests.sh` and
  `CLAUDE.md` skip it, but a bare `nix fmt` would not (the
  `buildRustCrate_vendoredIsUpstreamPlusPatches` check catches that).
* **Only crate2nix-specific glue goes into `default.nix`**, not into patches.

## Making a change

The layout of the directory, how to record a change as a patch, how to update to
a newer nixpkgs and the tests are described in
[`nix/build-rust-crate/README.md`](https://github.com/nix-community/crate2nix/blob/master/nix/build-rust-crate/README.md).

## Contributing to nixpkgs

Pull requests that improve nixpkgs' `buildRustCrate` help all its users, also
those of crate2nix. We pick up what is merged there with the next update of the
pinned revision. Help with proposing our patches there is welcome. To test
crate2nix against your nixpkgs checkout, see [Hacking on `buildRustCrate` in
nixpkgs](/crate2nix/50_contributing/05_code/#hacking-on-buildrustcrate-in-nixpkgs).
