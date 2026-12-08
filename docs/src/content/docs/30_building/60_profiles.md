---
title: Cargo profiles
---

crate2nix can build crates with the settings of a cargo
[profile](https://doc.rust-lang.org/cargo/reference/profiles.html):
optimization level, debug info, LTO, codegen units, panic strategy,
per-package overrides and custom profiles, as set in the `[profile.*]`
sections of your `Cargo.toml`.

Profiles are opt-in: they apply when you choose a profile or change one from
Nix, or with `applyCargoProfiles = true` (see
[`applyCargoProfiles`](#applycargoprofiles)). Otherwise crates are
built as by crate2nix versions without profile support, and the `[profile.*]`
sections of `Cargo.toml` are ignored.

By default, only the settings that a profile sets become `rustc` flags; the
others keep `buildRustCrate`'s defaults. To also get cargo's defaults for
them, e.g. 16 codegen units, pass `cargoProfileDefaults = true` (see
[`cargoProfileDefaults`](#cargoprofiledefaults)).

:::note
A later release may apply profiles, or cargo's defaults, without being asked.
Pass `applyCargoProfiles` and `cargoProfileDefaults` explicitly to keep your
builds as they are.
:::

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

Choosing a profile turns profiles on. The default is `null`, which means:
`"release"` if `release = true` (the default), `"dev"` if `release = false`,
and profiles only apply if something else turns them on (see
[`applyCargoProfiles`](#applycargoprofiles)). If both are set,
`cargoProfile` wins.

You can also choose the profile per crate you build:

```nix
cargoNix.rootCrate.build.override { cargoProfile = "dev"; }
```

Like `features`, this changes the profile of the whole dependency graph of
that build, and turns profiles on for it.

Which profile is used for which kind of build follows cargo:

| Build                         | Profile                                       |
| :---------------------------- | :-------------------------------------------- |
| `build`                       | the selected profile `P`                      |
| `runTests`                    | `test` if `P` is `dev`, otherwise `P`         |
| build scripts and proc-macros | `P` with its `build-override` section applied |

## `applyCargoProfiles`

The `Cargo.nix` argument `applyCargoProfiles` turns profiles on and off,
i.e. decides whether crates are built with the settings of the profile:

| `applyCargoProfiles` | Profiles apply                                                                                                                                                                                                                             |
| :------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `null` (default)     | if you pass `cargoProfile` or a non-empty `cargoProfiles`, `.cargo/config.toml` has `[profile.*]` settings that [`dotCargoConfig`](/crate2nix/30_building/65_cargo_config/) applies, or for a build with `.override { cargoProfile = …; }` |
| `true`               | always, also to the `[profile.*]` sections of `Cargo.toml` alone                                                                                                                                                                           |
| `false`              | never: `cargoProfile` then only chooses between `release` and `dev` builds                                                                                                                                                                 |

When profiles don't apply, crates are built as by crate2nix versions without
profile support: crate2nix passes only `release` (from `release`, or from
the root profile of `cargoProfile`) and no profile flags to
`buildRustCrate`, so its defaults apply (`-C opt-level=3` for release
builds, `-C debuginfo=2` otherwise, one codegen unit).

To build with the `[profile.*]` sections of your `Cargo.toml` without
choosing a profile:

```nix
pkgs.callPackage ./Cargo.nix { applyCargoProfiles = true; }
```

```bash
nix build -f Cargo.nix --arg applyCargoProfiles true rootCrate.build
```

## `cargoProfileDefaults`

Cargo has defaults for the settings that a profile leaves out, e.g. 16
codegen units, and some of them differ from `buildRustCrate`'s. The
`Cargo.nix` argument `cargoProfileDefaults` decides which ones apply when
profiles apply:

* `false` (the default): only the settings of the profile become flags,
  from `Cargo.toml` (including `inherits`, `package` and `build-override`),
  `cargoProfiles` and `.cargo/config.toml`. For settings that the profile
  leaves out, `buildRustCrate`'s defaults apply. The exception are
  `debug-assertions` and `overflow-checks`, which always follow the profile
  (see below).
* `true`: the profile starts with cargo's built-in settings of `dev` or
  `release` (the root profile that it is derived from), and the defaults that
  cargo computes apply, too. The flags are those that cargo passes.

A setting that the profile leaves out gives:

| Setting            | `cargoProfileDefaults = false`                                                  | `cargoProfileDefaults = true`                                  |
| :----------------- | :------------------------------------------------------------------------------ | :------------------------------------------------------------- |
| `codegen-units`    | `buildRustCrate`'s 1 codegen unit                                               | 16 codegen units, also for build scripts                       |
| `lto`              | no flag; libraries keep their LLVM bitcode                                      | `-C embed-bitcode=no` for all crates and build scripts         |
| `strip`            | no flag                                                                         | `-C strip=debuginfo` if no crate of the profile has debug info |
| `debug-assertions` | `-C debug-assertions=on` for `dev`, `off` for `release` (see below)             | `-C debug-assertions=on` for `dev`, `off` for `release`        |
| `overflow-checks`  | `-C overflow-checks=on` for `dev`, `off` for `release` (see below)              | `-C overflow-checks=on` for `dev`, `off` for `release`         |
| `opt-level`        | no flag: `buildRustCrate`'s `-C opt-level=3` for `release`, rustc's 0 for `dev` | `-C opt-level=3` for `release`, `0` for `dev`                  |
| `debug`            | no flag: `buildRustCrate`'s `-C debuginfo=2` for `dev`, none for `release`      | `-C debuginfo=0` for `release`, `2` for `dev`                  |

`debug-assertions` and `overflow-checks` get cargo's defaults in both modes:
without them, rustc derives both from the optimization level, so a profile
that only sets `opt-level`, e.g. `opt-level = 1` for `dev` or
`package."*".opt-level = 3`, would silently turn debug assertions and
overflow checks off, and `opt-level = 0` for `release` would turn them on.
With cargo, they depend on the profile only.

Turn it on to build like cargo, e.g. to get the same binaries as
`cargo build --release` or to compile faster with 16 codegen units:

```nix
pkgs.callPackage ./Cargo.nix {
  applyCargoProfiles = true;
  cargoProfileDefaults = true;
}
```

Leave it off if you add `rustc` flags yourself that need other settings, in
particular `-C lto` in `extraRustcOpts` (crate overrides,
[`crateConfig`](/crate2nix/30_building/35_crate_config/) or a
`buildRustCrate` wrapper): LTO needs the LLVM bitcode of the dependencies,
and rustc rejects `-C lto` together with `-C embed-bitcode=no`. Better, set
`lto` in the profile, which works in both modes (see
[LTO and embedded bitcode](#lto-and-embedded-bitcode)).

`cargoProfileDefaults` has no effect when profiles don't apply.

## Passing the arguments

`applyCargoProfiles`, `cargoProfileDefaults`, `cargoProfile` and
`cargoProfiles` are arguments of the generated `Cargo.nix`:

```nix
pkgs.callPackage ./Cargo.nix {
  cargoProfile = "release-small";
  cargoProfileDefaults = true;
}
```

With [`tools.nix`](/crate2nix/20_generating/20_auto_generating/),
`appliedCargoNix` passes `cargoProfile`, `applyCargoProfiles`,
`cargoProfileDefaults` and the other arguments of `Cargo.nix` on to it. To
build with several profiles, use `.override` of its result, or call the
result of `generatedCargoNix` yourself:

```nix
let
  crate2nix-tools = pkgs.callPackage "${crate2nix}/tools.nix" { };
  cargoNix = crate2nix-tools.appliedCargoNix {
    name = "my-project";
    src = ./.;
    applyCargoProfiles = true;
    cargoProfileDefaults = true;
  };
  # Another profile.
  small = (cargoNix.override { cargoProfile = "release-small"; }).rootCrate.build;
  # Another profile, with generatedCargoNix.
  small' = (pkgs.callPackage (crate2nix-tools.generatedCargoNix {
    name = "my-project";
    src = ./.;
  }) { cargoProfile = "release-small"; }).rootCrate.build;
in
cargoNix.rootCrate.build
```

In a flake with flake-parts, `tools.${system}.appliedCargoNix` takes the same
arguments:

```nix
perSystem = { system, ... }:
  let
    cargoNix = inputs.crate2nix.tools.${system}.appliedCargoNix {
      name = "my-project";
      src = ./.;
      applyCargoProfiles = true;
    };
  in
  {
    packages.default = cargoNix.rootCrate.build;
    packages.dev = cargoNix.rootCrate.build.override { cargoProfile = "dev"; };
  };
```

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
  packages.default =
    (pkgs.callPackage ./Cargo.nix { applyCargoProfiles = true; }).rootCrate.build;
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
* the built-in profiles `dev`, `release`, `test` and `bench`, without
  settings unless `Cargo.toml` has some.

Profiles are resolved at generation time: `inherits` chains are followed, so
`Cargo.nix` contains the settings of every profile, including those it
inherits, but not cargo's built-in defaults, which `Cargo.nix` adds with
[`cargoProfileDefaults`](#cargoprofiledefaults). After changing a profile,
regenerate `Cargo.nix`.

## Settings

| Cargo setting      | crate2nix                                                                                                                                                                                                                                                                                                                 |
| :----------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `opt-level`        | `-C opt-level=…`                                                                                                                                                                                                                                                                                                          |
| `debug`            | `-C debuginfo=…`; accepts `true`, `false`, `0`, `1`, `2`, `"none"`, `"line-directives-only"`, `"line-tables-only"`, `"limited"`, `"full"`                                                                                                                                                                                 |
| `split-debuginfo`  | `-C split-debuginfo=…`                                                                                                                                                                                                                                                                                                    |
| `strip`            | `-C strip=…`; with `cargoProfileDefaults`, like cargo, `strip` defaults to `"debuginfo"` if `debug` is off for all crates (crate2nix checks the whole profile, including all `package` sections, so it strips in fewer cases than cargo). Note that nixpkgs' stdenv also strips release builds unless `dontStrip = true`. |
| `debug-assertions` | `-C debug-assertions=…`                                                                                                                                                                                                                                                                                                   |
| `overflow-checks`  | `-C overflow-checks=…`                                                                                                                                                                                                                                                                                                    |
| `lto`              | `-C lto=…` for crates that link final artifacts (binaries, `cdylib`, `staticlib`, test executables). With `cargoProfileDefaults`, crates are built with `-C embed-bitcode=no` unless LTO is on (see below).                                                                                                               |
| `panic`            | `-C panic=…`; see below                                                                                                                                                                                                                                                                                                   |
| `codegen-units`    | `codegenUnits` of `buildRustCrate`, and `-C codegen-units=…` for build scripts                                                                                                                                                                                                                                            |
| `rpath`            | `-C rpath`                                                                                                                                                                                                                                                                                                                |
| `incremental`      | ignored: Nix builds are never incremental                                                                                                                                                                                                                                                                                 |
| `build-override`   | applied to build scripts, proc-macros and their dependencies                                                                                                                                                                                                                                                              |
| `package.<name>`   | applied to the crate `<name>` (also `<name>@<version>` or `<name>:<version>`); `package."*"` to all non-workspace crates                                                                                                                                                                                                  |

As in cargo, `package."*"` and `package.<name>` are applied after
`build-override`, so they win.

The profile also selects what `buildRustCrate` sets for build scripts:
`PROFILE` is `release` if the profile is `release` or inherits from it, and
`debug` otherwise. `OPT_LEVEL` and `DEBUG` are those of `release` or `dev`,
respectively, not the settings of a custom profile (see
[Limitations](#limitations)).

### LTO and embedded bitcode

* With `lto = false` (cargo's default), cargo builds all crates with
  `-C embed-bitcode=no`, which makes builds faster and libraries smaller.
  crate2nix does the same with `cargoProfileDefaults = true`, also when the
  profile leaves `lto` out
  ([#130](https://github.com/nix-community/crate2nix/issues/130)). With
  `cargoProfileDefaults = false`, `lto = false` gives no flag (rustc's
  default is the same: no LTO across crates) and the libraries keep their
  bitcode, so that `-C lto` added to `extraRustcOpts` still works.
* With `lto = true`/`"fat"` or `"thin"`, libraries are built with embedded
  bitcode and the crates that link final artifacts with `-C lto=…`, in both
  modes.
* `lto = "off"` disables LTO completely: all crates except proc-macros are
  built with `-C lto=off`, with `cargoProfileDefaults = true` also with
  `-C embed-bitcode=no`.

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

If a profile doesn't set `codegen-units`, `buildRustCrate`'s default of one
codegen unit applies, or cargo's default (16 for non-incremental builds) with
`cargoProfileDefaults = true`. 16 codegen units compile faster, but the code
can be slightly slower.

## Changing profiles from Nix

When you can't change `Cargo.toml`, you can change the profiles from Nix with
`cargoProfiles`, which also turns profiles on. It is merged over the profiles
from `Cargo.toml`, one setting at a time:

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
  `-C debuginfo=…` to `extraRustcOpts`. With `cargoProfileDefaults = true`,
  if no crate of the profile has debug info, the profile strips it
  (`-C strip=debuginfo`) from every crate, including the binary it would be
  linked into; then also add `-C strip=none` to the binary's crate. In both
  modes, set `dontStrip = true` for it.
* `targetFeatures` and `extraTargetFlags` are independent of the profile and
  apply to all profiles.
* [Feature unification](/crate2nix/30_building/25_feature_unification/): the
  profile doesn't affect features; with different profiles, the dependency
  derivations differ and aren't shared.
* Cross-compilation: `build-override` applies to everything built for the
  build platform (build scripts, proc-macros and their dependencies). The
  other settings apply to the crates built for the host platform.
* `release`: deprecated in favour of `cargoProfile`, but fully functional: it
  still selects `release` or `dev`. Unlike `cargoProfile`, it doesn't turn
  profiles on.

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
* Turning profiles on, or `cargoProfileDefaults`, changes the flags of
  every crate, so the first build after that rebuilds everything.
