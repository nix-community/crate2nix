---
title: Cargo profiles
---

crate2nix builds crates the way cargo would with the same
[profile](https://doc.rust-lang.org/cargo/reference/profiles.html):
optimization level, debug info, LTO, codegen units, panic strategy,
per-package overrides and custom profiles, as set in the `[profile.*]`
sections of your `Cargo.toml`.

## Choosing a profile

`Cargo.nix` takes a `cargoProfile` argument, the name of the profile, like
`cargo build --profile`:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    cargoProfile = "release-lto";
  };
in
cargoNix.rootCrate.build
```

```bash
nix build -f Cargo.nix --argstr cargoProfile dev rootCrate.build
```

The default is `null`, which means: `"release"` if `release = true` (the
default), `"dev"` if `release = false`. So existing setups get the `release`
profile, including the settings from your `Cargo.toml`. If both are set,
`cargoProfile` wins.

You can also choose the profile per crate you build:

```nix
cargoNix.rootCrate.build.override { cargoProfile = "dev"; }
```

Like `features`, this changes the profile of the whole dependency graph of
that build.

Which profile is used for which kind of build follows cargo:

| Build                         | Profile                                       |
| :---------------------------- | :-------------------------------------------- |
| `build`                       | the selected profile `P`                      |
| `runTests`                    | `test` if `P` is `dev`, otherwise `P`         |
| build scripts and proc-macros | `P` with its `build-override` section applied |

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
    (pkgs.callPackage ./Cargo.nix { cargoProfile = "release-small"; }).rootCrate.build;
}
```

## Where profiles come from

`crate2nix generate` reads the profiles like cargo does and writes them into
`Cargo.nix` (and into the JSON output of `--format json`):

* the `[profile.*]` sections of the workspace root's `Cargo.toml`
  (profiles in other members' manifests are ignored with a warning, as by
  cargo),
* cargo's built-in defaults for `dev`, `release`, `test` and `bench`.

Profiles are fully resolved at generation time: `inherits` chains are
followed, so `Cargo.nix` contains the effective settings of every profile.
After changing a profile, regenerate `Cargo.nix`.

## Settings

| Cargo setting      | crate2nix                                                                                                                                                                                                                                                                                    |
| :----------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `opt-level`        | `-C opt-level=…`                                                                                                                                                                                                                                                                             |
| `debug`            | `-C debuginfo=…`; accepts `true`, `false`, `0`, `1`, `2`, `"none"`, `"line-directives-only"`, `"line-tables-only"`, `"limited"`, `"full"`                                                                                                                                                    |
| `split-debuginfo`  | `-C split-debuginfo=…`                                                                                                                                                                                                                                                                       |
| `strip`            | `-C strip=…`; like cargo, `strip` defaults to `"debuginfo"` if `debug` is off for all crates (crate2nix checks the whole profile, including all `package` sections, so it strips in fewer cases than cargo). Note that nixpkgs' stdenv also strips release builds unless `dontStrip = true`. |
| `debug-assertions` | `-C debug-assertions=…`                                                                                                                                                                                                                                                                      |
| `overflow-checks`  | `-C overflow-checks=…`                                                                                                                                                                                                                                                                       |
| `lto`              | `-C lto=…` for crates that link final artifacts (binaries, `cdylib`, `staticlib`, test executables). Libraries are built with `-C embed-bitcode=no` unless LTO is on (see below).                                                                                                            |
| `panic`            | `-C panic=…`; see below                                                                                                                                                                                                                                                                      |
| `codegen-units`    | `codegenUnits` of `buildRustCrate`                                                                                                                                                                                                                                                           |
| `rpath`            | `-C rpath`                                                                                                                                                                                                                                                                                   |
| `incremental`      | ignored: Nix builds are never incremental                                                                                                                                                                                                                                                    |
| `build-override`   | applied to build scripts, proc-macros and their dependencies                                                                                                                                                                                                                                 |
| `package.<name>`   | applied to the crate `<name>` (also `<name>@<version>` or `<name>:<version>`); `package."*"` to all non-workspace crates                                                                                                                                                                     |

As in cargo, `package."*"` and `package.<name>` are applied after
`build-override`, so they win.

The profile also selects what `buildRustCrate` sets for build scripts:
`PROFILE` is `release` if the profile is `release` or inherits from it, and
`debug` otherwise. `OPT_LEVEL` and `DEBUG` are those of `release` or `dev`,
respectively, not the settings of a custom profile (see
[Limitations](#limitations)).

### LTO and embedded bitcode

* With `lto = false` (the default for `release`), cargo builds all crates
  with `-C embed-bitcode=no`, which makes builds faster and libraries smaller.
  crate2nix does the same
  ([#130](https://github.com/nix-community/crate2nix/issues/130)).
* With `lto = true`/`"fat"` or `"thin"`, libraries are built with embedded
  bitcode and the crates that link final artifacts with `-C lto=…`.
* `lto = "off"` disables LTO completely: all crates except proc-macros are
  built with `-C lto=off`.

LTO can only be applied when the final artifact is linked, i.e. in the
derivation of the crate that has the binary. With many codegen units and fat
LTO, this step can take long; `codegen-units` applies to the LTO step, too
([#155](https://github.com/nix-community/crate2nix/issues/155)).

`buildRustCrate` compiles all library crate types of a crate with one `rustc`
call, and `rustc` rejects `-C lto` when it builds an `rlib` together with a
`cdylib` or `staticlib`, or a `dylib`. So a crate with e.g.
`crate-type = ["rlib", "cdylib"]` is built without LTO.

### Panic strategy

`panic = "abort"` applies to the crates of the build, but, like cargo,
not to tests, build scripts and proc-macros, which always unwind.
A crate that's needed both by a binary and by a build script is built twice,
once per strategy.

### Codegen units

If a profile doesn't set `codegen-units`, crate2nix uses cargo's default (16
for non-incremental builds), not `buildRustCrate`'s default of one codegen
unit. This compiles faster, but can make the code slightly slower than with
earlier crate2nix versions. Set `codegen-units = 1` in your profile to keep
the old behaviour.

## Changing profiles from Nix

When you can't change `Cargo.toml`, you can change the profiles from Nix with
`cargoProfiles`. It is merged over the profiles from `Cargo.toml`, one setting
at a time:

```nix
pkgs.callPackage ./Cargo.nix {
  cargoProfiles = {
    release.debug = 1;
    release.package.image.opt-level = 3;
    # A new profile needs `inherits`.
    release-debug = { inherits = "release"; debug = true; };
  };
}
```

The structure is that of the `[profile]` table of `Cargo.toml`, as parsed by
`builtins.fromTOML`. Since `inherits` chains are resolved when `Cargo.nix` is
generated, a change to `release` doesn't propagate to profiles from
`Cargo.toml` that inherit from it. New profiles in `cargoProfiles` start with
the settings of the profile they inherit from, including your changes to it.

## Interactions

* [`crateOverrides`](/crate2nix/30_building/30_crateoverrides/) and
  [`crateConfig`](/crate2nix/30_building/35_crate_config/): the profile's
  flags are passed in `extraRustcOpts` (and `extraRustcOptsForBuildRs` for
  build scripts). Flags that `crateConfig` or a crate override appends come
  after the profile's flags and win, so you can still tweak single crates
  without changing `Cargo.toml`. A crate override that sets `extraRustcOpts`
  without appending to `attrs.extraRustcOpts` drops the profile's flags. Both
  can also set `codegenUnits`.
* Debug info for single crates
  ([#345](https://github.com/nix-community/crate2nix/issues/345)): prefer
  `cargoProfiles.release.package.<name>.debug = 1;` over adding
  `-C debuginfo=…` to `extraRustcOpts`. If no crate of the profile has debug
  info, the profile strips it (`-C strip=debuginfo`) from every crate,
  including the binary it would be linked into; then also add
  `-C strip=none` to the binary's crate, and set `dontStrip = true` for it.
* `targetFeatures` and `extraTargetFlags` are independent of the profile and
  apply to all profiles.
* [Feature unification](/crate2nix/30_building/25_feature_unification/): the
  profile doesn't affect features; with different profiles, the dependency
  derivations differ and aren't shared.
* Cross-compilation: `build-override` applies to everything built for the
  build platform (build scripts, proc-macros and their dependencies). The
  other settings apply to the crates built for the host platform.
* `release`: deprecated in favour of `cargoProfile`, but fully functional: it
  still selects `release` or `dev`.

## Limitations

* Cargo's implicit `build-override` defaults (e.g. `opt-level = 0` for build
  scripts in release builds unless they're also normal dependencies) aren't
  applied: build scripts get the profile's settings plus an explicit
  `build-override` section.
* Build scripts see `OPT_LEVEL` and `DEBUG` of `release` or `dev`, not those
  of the profile: `buildRustCrate` derives them from its `release` argument.
* Conditional dependencies on `cfg(debug_assertions)` are resolved as if
  debug assertions were off, whatever the profile.
* Profile settings that need cargo's unstable features (`-Z` flags,
  `trim-paths`, `profile-rustflags`) aren't supported.
* `CARGO_PROFILE_*` environment variables aren't read; use `cargoProfiles`
  instead. Profiles from `.cargo/config.toml` are merged in with
  [`dotCargoConfig`](/crate2nix/30_building/65_cargo_config/), before
  `cargoProfiles`.
* `build-from-json.nix`, which builds from the JSON output, ignores the
  profiles in it.
* Build scripts don't see `CARGO_CFG_DEBUG_ASSERTIONS` and
  `CARGO_CFG_PANIC`, and conditional dependencies on `cfg(panic = "…")` are
  resolved without the profile.
* Changing the profile rebuilds every crate, since the flags are part of each
  derivation. This is also the case with cargo.
* Switching an existing setup to profile support changes the flags of every
  crate (e.g. `-C embed-bitcode=no`, `debug` from your profile), so the first
  build after upgrading rebuilds everything.
