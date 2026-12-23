---
title: buildRustCrate fork & nixpkgs
description: When crate2nix uses its own variant of nixpkgs' buildRustCrate, and how to use it or not.
---

A `Cargo.nix` builds each crate with a `buildRustCrate` function. There are two:

* [nixpkgs'
  `buildRustCrate`](https://github.com/NixOS/nixpkgs/tree/master/pkgs/build-support/rust/build-rust-crate),
  `pkgs.buildRustCrate`: the [default](/crate2nix/30_building/90_build_rust_crate/#when-is-it-used).
* crate2nix's `buildRustCrate`: a copy of it from a pinned nixpkgs revision plus
  [a small series of patches](https://github.com/nix-community/crate2nix/tree/master/nix/build-rust-crate/patches).
  You opt in, see [When is it used?](#when-is-it-used)

crate2nix has its own copy because many of its features and bug fixes also need
a change in `buildRustCrate`. It is meant to be a drop-in replacement: it only
adds things and fixes bugs. For the reasons and the list of changes, see
[buildRustCrate fork: design](/crate2nix/70_design/30_build_rust_crate/).

## When is it used?

* **With [`baseConfig = "0.16"`](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig)**,
  if your `Cargo.nix` is generated with [`--no-embed-lib`](/crate2nix/30_building/20_crate2nix_config/#shipped-with-crate2nix-or-embedded).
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

* [doctests](/crate2nix/37_testing/20_tests/#doctests): the `doctests` check of
  [crate2nixConfig](/crate2nix/30_building/30_flakes/#checks-in-a-flake)
  (and `"doc"` in `runTests`),
* the [`clippy` and `clippyTests` checks](/crate2nix/37_testing/10_checks/#clippy),
* [examples and benchmarks](/crate2nix/37_testing/40_examples_and_benches/):
  `examplesBuild`, `benchesBuild` and the `examples` and `benches` checks,
* the [API docs](/crate2nix/30_building/50_api_docs/): `doc`,
  `docWithDependencies` and the `docs` check,
* [`CARGO_CFG_TARGET_HAS_ATOMIC` and `CARGO_CFG_TARGET_FEATURE` in build
  scripts](#build-scripts-target-atomics-and-features).

Under nixpkgs' `buildRustCrate`, these fail with an error that says so. The
exception is the crate attribute `targetCfgFromRustc`, which it silently ignores.

You should also use it if

* your settings build a crate twice in different ways, e.g. [`buildPlatform` or
  `targetPlatform`](/crate2nix/32_configuring/40_build_platform_crates/)
  settings or a profile's `build-override`: with nixpkgs', `rustc` can fail or pick
  the wrong copy,
* a proc-macro package has binaries or integration tests that use its macro,
* a build script, integration test or binary not named like the package reads
  [`CARGO_CRATE_NAME`](#known-limitations),
* you want [reproducible builds](#known-limitations) of crates whose build script
  runs `configure`, e.g. `jemalloc-sys`,
* you hit another of the [bugs that it fixes](/crate2nix/70_design/30_build_rust_crate/#bug-fixes).

`runTests` with a [list of kinds](/crate2nix/37_testing/20_tests/#only-some-kinds-of-tests)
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

With the [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts):

```nix
perSystem.crate2nix.args.buildRustCrateForPkgs = inputs.crate2nix.lib.buildRustCrateForPkgs;
```

`buildRustCrateForPkgs` is also an option of
[`crate2nix-config.nix`](/crate2nix/30_building/20_crate2nix_config/#settings-of-the-whole-build),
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
[toolchain](/crate2nix/35_toolchains/30_using_a_rust_overlay/), override `rustc`,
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

## What changes when you switch

It accepts all arguments of `pkgs.buildRustCrate` with the same meaning. You can
notice these differences:

* **All crates rebuild once**, since the metadata hash is part of every crate.
  Libraries get other file names, too.
* **`useClippy`** also checks the binaries and their tests, so a build that denies
  warnings can fail that passed with nixpkgs'.
* **`links`**: dependents see *additional* `DEP_<LINKS>_*` variables if the key
  differs from the crate's name without a `-sys` suffix. Keys that don't give a
  shell variable name, e.g. `glib-2.0`, are skipped. A variable that is already
  set, e.g. by a crate override, is kept. The variables named after the crate
  stay as they are.
* **`passthru`**: every derivation has a `crate2nix` attribute, the
  [marker](/crate2nix/70_design/30_build_rust_crate/#detecting-crate2nixs-buildrustcrate).
  A crate override that sets `passthru` replaces it, and then e.g. the doctest
  and clippy checks fail for that crate as if it was built with nixpkgs', and
  so do the API docs of the crate and of the members that depend on it
  (`docWithDependencies`); `doc.includeInDependents = false` leaves it out.
* **The nixpkgs revision of `buildRustCrate` is pinned**: changes to it in your
  nixpkgs (also your own patches or overlays of `pkgs.buildRustCrate`) have no
  effect.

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
[crate override](/crate2nix/32_configuring/30_native_dependencies/):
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
  `cfg(target_has_atomic = ...)` and `cfg(target_feature = ...)` with the
  atomic widths that nixpkgs knows and only the features in
  `targetFeatures`. Newer nixpkgs provides the atomic widths of rustc's
  targets as `rust.platform.target-has-atomic`
  ([NixOS/nixpkgs#604722](https://github.com/NixOS/nixpkgs/pull/604722)); with older
  nixpkgs, `Cargo.nix` approximates them from the CPU. For unusual targets,
  the two can differ: then correct `Cargo.nix` with
  `extraTargetFlags.has_atomic` or `targetFeatures`.

## Known limitations

Only nixpkgs' `buildRustCrate` has these:

* **`CARGO_CRATE_NAME`** is the name of the library (with `-` replaced by `_`)
  for all targets of a package. cargo sets it per target: e.g.
  `build_script_build` for the build script, and the binary's name for a
  binary. So the value is only right for the library and for binaries named like
  the package (the default binary). See
  [#158](https://github.com/nix-community/crate2nix/issues/158). crate2nix's sets
  it per target like cargo, unless you set another value than the library's
  name, e.g. with `env.CARGO_CRATE_NAME` in crate2nixConfig: that value applies
  to all targets with both. If a crate override changes `libName`, all targets
  still get the original library name, unless it sets `CARGO_CRATE_NAME`, too.
* **The output of build scripts** is installed completely, in
  `lib/<crate>.opt`, and so is the `config.log` of autoconf's `configure`. Both
  often have temporary paths and times, so that e.g. `jemalloc-sys` isn't
  reproducible. crate2nix's installs only the lines that start with `cargo:`, and
  an empty `config.log`. With both builders, `nix log` shows everything that the
  build script printed. Outputs can still contain the path of the build directory,
  which is always the same in the Linux sandbox. See
  [#114](https://github.com/nix-community/crate2nix/issues/114), also for a
  workaround.

Both `buildRustCrate` functions have these:

* **Only the crate's own source** is available during its build, not e.g.
  other directories of the workspace. See [Known
  Restrictions](/crate2nix/90_reference/20_known_restrictions/) for a workaround.
* **Examples and benchmarks** are never built by `build`, only by
  [`examplesBuild` and `benchesBuild`](/crate2nix/37_testing/40_examples_and_benches/),
  which need crate2nix's.

## Contributing

To change crate2nix's `buildRustCrate`, see [Contributing:
buildRustCrate](/crate2nix/50_contributing/07_build_rust_crate/).
