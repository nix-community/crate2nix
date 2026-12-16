# crate2nix's buildRustCrate

crate2nix's variant of nixpkgs' `buildRustCrate`
([pkgs/build-support/rust/build-rust-crate](https://github.com/NixOS/nixpkgs/tree/master/pkgs/build-support/rust/build-rust-crate)).
crate2nix is closely coupled to `buildRustCrate`, and new crate2nix features
(e.g. building examples and benches, doctests) need changes to it. Shipping our
own copy lets us add them without waiting for a nixpkgs release, while keeping
the changes small enough to propose them back to nixpkgs.

User documentation, with the list of changes and their nixpkgs pull requests:
<https://nix-community.github.io/crate2nix/30_building/50_build_rust_crate/>.

## Upstream revision

`vendored/` is a copy of `pkgs/build-support/rust/build-rust-crate` from
nixpkgs at the revision in [`upstream.json`](./upstream.json), currently
[`89db5ee865dba0736efc680a51a726e7fb4152d7`](https://github.com/NixOS/nixpkgs/tree/89db5ee865dba0736efc680a51a726e7fb4152d7/pkgs/build-support/rust/build-rust-crate),
plus the patches in `patches/`.

## Layout

* `vendored/`: the upstream directory with `patches/` applied. Do not edit
  it without recording a patch, see below.
* `patches/`: crate2nix's changes to `vendored/`, applied in file name order.
* `upstream.json`: the nixpkgs revision (and its narHash) that `vendored/` is
  copied from.
* `COPYING`: nixpkgs' license (MIT), which applies to `vendored/` and
  `patches/`.
* `default.nix`: crate2nix's own layer. It wires `vendored/` up like nixpkgs'
  `all-packages.nix` and marks the builder (see below).
* `tests.nix`: checks, part of `nix flake check` via `../../tests.nix`.
* `update.sh`: re-vendors from a nixpkgs revision and manages the patches.

## Policy

* **Drop-in.** crate2nix's `buildRustCrate` accepts exactly the arguments of
  nixpkgs' `buildRustCrate` (at the vendored revision) with the same behaviour,
  except for the bug fixes in `patches/`, so `buildRustCrateForPkgs pkgs` can
  replace `pkgs.buildRustCrate`. Patches may only add things and fix bugs.
* **Opt-in.** The generated `Cargo.nix` and `appliedCargoNix` default to
  `pkgs.buildRustCrate`. Users opt in with the base config `"0.16"`, if the
  `Cargo.nix` doesn't embed crate2nix's library (an embedded one doesn't contain
  this directory), or by passing `buildRustCrateForPkgs`.
* **Both builders work.** Everything works with both builders, except features
  that need crate2nix's `buildRustCrate`: those fail with a clear error under
  `pkgs.buildRustCrate`. Such a feature adds its name to `marker.features` in
  `default.nix` and checks for it with `requireFeature` (or `supportsFeature`
  to fall back gracefully). The sample-project tests in `../../tests.nix` keep
  running with `pkgs.buildRustCrate`; a selection of them also runs with
  crate2nix's (`*_crate2nixBuildRustCrate`).
* **Upstreamable.** Keep `vendored/` as close to upstream as possible: one
  patch per feature, each with a description and its upstream status (e.g. a
  link to the nixpkgs PR). List it in the tables of the user documentation,
  too, with the same status. Keep the nixpkgs code style (`nixfmt`), and don't
  run crate2nix's formatter (`nixpkgs-fmt`) on `vendored/`. The formatting
  command in `run_tests.sh` and CLAUDE.md skips it, but a bare `nix fmt`
  would not (the `buildRustCrate_vendoredIsUpstreamPlusPatches` check catches
  that).
* **Only crate2nix-specific glue goes into `default.nix`**, not into patches.

## Changing the vendored code

1. Edit the files in `vendored/` (and add tests to `vendored/test/` like
   upstream would).
2. `./update.sh new-patch <short-name>` records the changes as
   `patches/NNNN-<short-name>.patch`. Edit its description at the top.
3. `./update.sh check` (and the `buildRustCrate_vendoredIsUpstreamPlusPatches`
   check) verifies that `vendored/` is exactly upstream + `patches/`.

`./update.sh diff` shows the whole patch layer against the pristine upstream
directory.

## Updating to a newer nixpkgs

```sh
nix/build-rust-crate/update.sh update            # latest nixos-unstable
nix/build-rust-crate/update.sh update <rev>      # or a specific revision
```

This re-copies the upstream directory, applies `patches/` and updates
`upstream.json`, `COPYING` and the revision in this README. If a patch does
not apply, revert with git, fix the patch (e.g. re-vendor without it,
re-apply the change by hand and record it with `new-patch`), and try again.
Drop patches that are upstream by now. Then:

* compare `buildRustCrateForPkgs` in `default.nix` with `buildRustCrate` in
  nixpkgs' `pkgs/top-level/all-packages.nix` at the new revision (the
  `buildRustCrate_sameDerivationsAsUpstream` check verifies it),
* run the tests (`./run_tests.sh`, or
  `nix build .#checks.x86_64-linux.buildRustCrate_upstreamTests` etc.).

## Tests

* `buildRustCrate_upstreamTests`: nixpkgs' own tests (`vendored/test`), all of
  them, with `pkgs.buildRustCrate` (also of `buildPackages`, `pkgsCross.*`)
  replaced by crate2nix's, plus the tests that the patches add. They are many
  tiny crates and build in well under a minute; most of them are even
  substituted from cache.nixos.org.
* `buildRustCrate_vendoredIsUpstreamPlusPatches`: `vendored/` is upstream +
  `patches/`.
* `buildRustCrate_sameDerivationsAsUpstream`: building crate2nix with it,
  without the patches in `derivationChangingPatches` (in `tests.nix`), gives
  exactly the derivations of nixpkgs' `buildRustCrate` at the vendored
  revision, also for test builds. This checks the wiring in `default.nix` and
  that the other patches only change builds with arguments that are off by
  default (`buildDoctests`, `useClippy`, `targetCfgFromRustc`, `testKinds`,
  `checkOnly`)
  and the builds of crates whose `links` key differs from their name, which
  crate2nix doesn't depend on. A patch that changes the default builds of
  crate2nix's dependencies goes into `derivationChangingPatches` and at the
  end of the series (so that the others apply without it). So far that is
  `0009-metadata-hash.patch`, which changes the `-C metadata` hash of all
  crates (see its description for what is in the hash), and
  `0010-own-proc-macro.patch`, which changes `lib.sh`, a part of the build
  script of all crates.
* `*_crate2nixBuildRustCrate` in `../../tests.nix`: sample projects built with
  it.
* `toolsAppliedCargoNix_crate2nix*` in `../perSystem-tools/flake-module.nix`:
  `appliedCargoNix` uses `pkgs.buildRustCrate` by default, and opting in with
  `buildRustCrateForPkgs` works.
* `testBuildRustCrate_*` in `../../tools-tests/tests.nix`: the marker
  helpers.

## License

The files in `vendored/` are from nixpkgs and, like the patches to them, are
under nixpkgs' MIT license, see [`COPYING`](./COPYING).
