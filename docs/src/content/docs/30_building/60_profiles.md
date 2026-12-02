---
title: Cargo profiles
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet. This page documents a proposed API for
[#140](https://github.com/nix-community/crate2nix/issues/140),
[#345](https://github.com/nix-community/crate2nix/issues/345),
[#155](https://github.com/nix-community/crate2nix/issues/155) and
[#130](https://github.com/nix-community/crate2nix/issues/130). Feedback welcome
on the issues.
:::

Today, crate2nix only knows a `release` switch: with `release = true` (the
default), crates are built with `-C opt-level=3`, otherwise with
`-C debuginfo=2`. The `[profile.*]` sections of `Cargo.toml` are ignored.

With profile support, crate2nix builds crates the way cargo would with the
same profile: optimization level, debug info, LTO, codegen units, panic
strategy, per-package overrides and custom profiles.

## Choosing a profile

`Cargo.nix` takes a `profile` argument, the name of the profile, like
`cargo build --profile`:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    profile = "release-lto";
  };
in
cargoNix.rootCrate.build
```

```bash
nix build -f Cargo.nix --argstr profile dev rootCrate.build
```

The default is `null`, which means: `"release"` if `release = true` (the
default), `"dev"` if `release = false`. So existing setups get the `release`
profile, now including the settings from your `Cargo.toml`. If both are set,
`profile` wins.

You can also choose the profile per crate you build:

```nix
cargoNix.rootCrate.build.override { profile = "dev"; }
```

Like `features`, this changes the profile of the whole dependency graph of
that build.

Which profile is used for which kind of build follows cargo:

| Build                                        | Profile                                                                 |
| :------------------------------------------- | :---------------------------------------------------------------------- |
| `build`                                      | the selected profile `P`                                                |
| `runTests`, `buildTests`, doctests           | `test` if `P` is `dev`, otherwise `P`                                   |
| `buildBenches`                               | `bench` if `P` is `dev` or `release`, otherwise `P`                     |
| build scripts and proc-macros                | `P` with its `build-override` section applied                           |

## Example

```toml
# Cargo.toml (workspace root)
[profile.release]
debug = "line-tables-only"
lto = "thin"
codegen-units = 16

[profile.release.package.image]
opt-level = 3

[profile.release.package."*"]
debug = false

[profile.release-small]
inherits = "release"
opt-level = "z"
lto = true
panic = "abort"
strip = true
```

```nix
{
  packages.default = (pkgs.callPackage ./Cargo.nix { }).rootCrate.build;
  packages.small =
    (pkgs.callPackage ./Cargo.nix { profile = "release-small"; }).rootCrate.build;
}
```

## Where profiles come from

`crate2nix generate` reads the profiles like cargo does and writes them into
`Cargo.nix` (and into the JSON output):

* the `[profile.*]` sections of the workspace root's `Cargo.toml`
  (profiles in other members' manifests are ignored with a warning, as by
  cargo),
* `[profile.*]` sections from
  [`.cargo/config.toml`](/crate2nix/30_building/65_cargo_config/), which win
  over `Cargo.toml`,
* cargo's built-in defaults for `dev`, `release`, `test` and `bench`.

Profiles are fully resolved at generation time: `inherits` chains are
followed, so `Cargo.nix` contains the effective settings of every profile.
After changing a profile, regenerate `Cargo.nix`.

## Settings

| Cargo setting      | crate2nix                                                                                                                                                                                       |
| :----------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `opt-level`        | `-C opt-level=…`                                                                                                                                                                                |
| `debug`            | `-C debuginfo=…`; accepts `true`, `false`, `0`, `1`, `2`, `"none"`, `"line-directives-only"`, `"line-tables-only"`, `"limited"`, `"full"`                                                       |
| `split-debuginfo`  | `-C split-debuginfo=…`                                                                                                                                                                          |
| `strip`            | `-C strip=…`; like cargo, `strip` defaults to `"debuginfo"` if `debug` is off for all crates. Note that nixpkgs' stdenv also strips binaries unless `dontStrip = true`.                         |
| `debug-assertions` | `-C debug-assertions=…`                                                                                                                                                                         |
| `overflow-checks`  | `-C overflow-checks=…`                                                                                                                                                                          |
| `lto`              | `-C lto=…` for final artifacts (binaries, `cdylib`, `staticlib`, test and bench executables). Libraries in the graph are built with `-C embed-bitcode=yes` only when LTO is on (see below).   |
| `panic`            | `-C panic=…`; see below                                                                                                                                                                         |
| `codegen-units`    | `codegenUnits` of `buildRustCrate`                                                                                                                                                              |
| `rpath`            | `-C rpath`                                                                                                                                                                                      |
| `incremental`      | ignored: Nix builds are never incremental                                                                                                                                                      |
| `build-override`   | applied to build scripts, proc-macros and their dependencies                                                                                                                                    |
| `package.<name>`   | applied to the crate `<name>`; `package."*"` to all non-workspace crates                                                                                                                        |

The profile also sets the environment variables cargo sets for build scripts:
`PROFILE` (`release` or `debug`, depending on whether the profile inherits from
`release` or `dev`), `OPT_LEVEL` and `DEBUG`.

### LTO and embedded bitcode

* With `lto = false` (the default for `release`), cargo builds dependencies
  with `-C embed-bitcode=no`, which makes builds faster and libraries smaller.
  crate2nix does the same
  ([#130](https://github.com/nix-community/crate2nix/issues/130)).
* With `lto = true`/`"fat"` or `"thin"`, libraries are built with embedded
  bitcode and the final artifacts with `-C lto=…`.
* `lto = "off"` disables LTO completely, like `-C lto=off`.

LTO can only be applied when the final artifact is linked, i.e. in the
derivation of the workspace member that has the binary. With many codegen
units and fat LTO, this step can take long; `codegen-units` applies to the
LTO step, too
([#155](https://github.com/nix-community/crate2nix/issues/155)).

### Panic strategy

`panic = "abort"` applies to the crates of the build, but, like cargo,
not to tests, benchmarks, build scripts and proc-macros, which always unwind.
A crate that's needed both by a binary and by a build script is built twice,
once per strategy.

### Codegen units

`buildRustCrate` builds crates with one codegen unit by default (cargo's
default is 16 for non-incremental builds), which gives slightly faster code
and slower compilation. If a profile sets `codegen-units`, crate2nix uses it;
if not, the `buildRustCrate` default (`defaultCodegenUnits`) stays.

## Interactions

* [`crateOverrides`](/crate2nix/30_building/30_crateoverrides/): flags from
  `extraRustcOpts` in an override come after the profile's flags and win, so
  you can still tweak single crates, e.g. to add debug info to one crate
  ([#345](https://github.com/nix-community/crate2nix/issues/345)) without
  changing `Cargo.toml`. An override can also set `codegenUnits`.
* `targetFeatures` and `extraTargetFlags` are independent of the profile and
  apply to all profiles.
* [Feature unification](/crate2nix/30_building/25_feature_unification/): the
  profile doesn't affect features; with different profiles, the dependency
  derivations differ and aren't shared.
* Cross-compilation: `build-override` applies to everything built for the
  build platform (build scripts, proc-macros). The other settings apply to
  the crates built for the host platform.
* `release`: still works and selects `release` or `dev`. It may be
  deprecated in favour of `profile` in a later release.

## Limitations

* Profile settings that need cargo's unstable features (`-Z` flags,
  `trim-paths`, `profile-rustflags`) aren't supported yet.
* Changing the profile rebuilds every crate, since the flags are part of each
  derivation. This is also the case with cargo.
* Switching an existing setup to profile support changes the flags of every
  crate (e.g. `-C embed-bitcode=no`, `debug` from your profile), so the first
  build after upgrading rebuilds everything.

## Open questions / alternatives

* Cargo applies some implicit `build-override` defaults (e.g. `opt-level = 0`
  for build scripts in release unless they're also normal dependencies).
  Should crate2nix copy that, which means building such crates twice?
* Default for `codegen-units`: keep `buildRustCrate`'s `1` (fewer surprises
  for existing users) or use cargo's defaults (16 / 256)?
* Should it be possible to define or modify profiles from Nix (e.g.
  `profiles.release.debug = 1;`) instead of only selecting one? That would
  help when `Cargo.toml` can't be changed.
* Should `release` be deprecated, and when?
* Name of the argument: `profile` (like `cargo --profile`) or `cargoProfile`?
