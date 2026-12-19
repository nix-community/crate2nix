---
title: Known Restrictions
---

If you feel limited by these restrictions, please do not hesitate to [file an
issue](https://github.com/nix-community/crate2nix/issues)! That gives us a feeling
of what is worth working on.

:::note[buildRustCrate]
`crate2nix` builds every crate with `buildRustCrate`, nixpkgs' or its own variant
of it. Its limitations (e.g. `CARGO_CRATE_NAME`), which nixpkgs it needs and
how the two differ are described in [buildRustCrate fork &
nixpkgs](/crate2nix/30_building/90_build_rust_crate/).
:::

`crate2nix` is tested with the nixpkgs in its
[flake.lock](https://github.com/nix-community/crate2nix/blob/master/flake.lock).

## nixpkgs version

Since crate2nix 0.16, `Cargo.nix` (with its embedded library or, with
`--no-embed-lib`, crate2nix's) and [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
need **nixpkgs 26.11 or later**. They take rustc's `target_env` (for
dependencies under `cfg(target_env = "...")`) from nixpkgs'
`rust.platform.env`, which older nixpkgs lack. With them, evaluating such a
dependency is an error. Most larger dependency graphs have one, e.g. through
`getrandom` on Linux. If you can't update nixpkgs yet, set `target_env`
yourself in `crate2nix-config.nix` or as an argument of `Cargo.nix` (JSON mode
has no such setting). It applies to the crates for the build platform, too:

```nix
{
  extraTargetFlags.env = "gnu"; # rustc's `target_env`, e.g. "musl" or "" for macOS
}
```

crate2nix's own [`buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/),
which the base config `"0.16"` uses, needs nixpkgs 26.11, too. With older
nixpkgs, also set `buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;`.

## Current restrictions

* A crate will only have access to its own source directory during build time
  and not e.g. to other directories in the same workspace. See
  [#346](https://github.com/nix-community/crate2nix/issues/346). As a workaround,
  give the crate a wider `src` with [crate2nixConfig](/crate2nix/30_building/20_crate2nix_config/),
  see [this recipe](/crate2nix/32_configuring/50_source_filtering/#recipe-crates-that-read-files-outside-of-their-directory).
  The crate is then rebuilt whenever any file in that source changes.
* Target-specific dependencies (`[target.'cfg(...)'.dependencies]`) are translated
  to Nix expressions. This should cover the common `cfg` values, but probably not
  all. Please let us know if you hit problems.
* Examples and benchmarks are [not built](/crate2nix/45_proposals/10_examples_and_benches/).
* Crates from [alternative registries](/crate2nix/32_configuring/80_private_registries/)
  only work with a sparse index and a `Cargo.nix` generated with `crate2nix
  generate`, not with `generatedCargoNix`.
* Cargo's `-Z build-std` isn't automatic. You can [build the standard library
  separately](/crate2nix/35_toolchains/40_build_std/) and pass it to target crates.

## Former restrictions, now supported

* Since 0.16: [Doctests](/crate2nix/37_testing/20_tests/#doctests) can be run.
  Other tests could be before, see [Rust tests](/crate2nix/37_testing/20_tests/).
* Since 0.16: Features are resolved as by cargo's feature resolver "2"
  when the project uses it (edition 2021 or later, or `resolver = "2"`): a crate
  used both as a build dependency (or by a proc-macro) and as a normal
  dependency no longer gets the union of the features of both uses. See
  [Feature resolver](/crate2nix/32_configuring/10_choosing_features/#feature-resolver).
* Since 0.15: Crates from [alternative and private
  registries](/crate2nix/32_configuring/80_private_registries/) with a sparse
  index.
* Since 0.11: Binaries whose `required-features` are not enabled are skipped, as
  with cargo, see [#129](https://github.com/nix-community/crate2nix/issues/129).
* Since 0.8: Local paths are no longer part of the generated build file through
  cargo's package IDs. The full opaque package ID is only used if you
  have the same package with the same version multiple times, which should be very
  rare.
* Since 0.8: Crates in sub directories of git repositories are found, see
  [#53](https://github.com/nix-community/crate2nix/issues/53).
* Since 0.7: Git sources with submodules.
* Since 0.6: [Renamed
  crates](https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html#renaming-dependencies-in-cargotoml)
  with an explicit `package` name.
* Since 0.4: Features can be [chosen at build
  time](/crate2nix/32_configuring/10_choosing_features/).
* Since 0.2: Dependencies are no longer filtered for a hard-coded "Linux x86_64"
  target platform.
