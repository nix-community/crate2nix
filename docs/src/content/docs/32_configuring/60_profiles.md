---
title: Cargo profiles
---

crate2nix can build crates with the settings of a cargo
[profile](https://doc.rust-lang.org/cargo/reference/profiles.html):
optimization level, debug info, LTO, codegen units, panic strategy,
per-package overrides and custom profiles, as set in the `[profile.*]`
sections of your `Cargo.toml`.

[By default](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig),
profiles are off. They apply when you choose a profile or change one from Nix, or with
`applyCargoProfiles = true` (see [`applyCargoProfiles`](#applycargoprofiles)). Otherwise
crates are built as by crate2nix versions without profile support, and the `[profile.*]`
sections of `Cargo.toml` are ignored.

[By default](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig), only
the settings that a profile sets become `rustc` flags; the others keep
`buildRustCrate`'s defaults. To also get cargo's defaults for them, e.g. 16 codegen
units, set `cargoProfileDefaults = true` (see
[`cargoProfileDefaults`](#cargoprofiledefaults)).

:::note
A later release may apply profiles, or cargo's defaults, without being asked.
Set `applyCargoProfiles` and `cargoProfileDefaults` explicitly, e.g. in
`crate2nix-config.nix`, to keep your builds as they are.
:::

The recommended `baseConfig = "0.16"` sets both `applyCargoProfiles` and
`cargoProfileDefaults`.

## Choosing a profile

The `cargoProfile` option of
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/) chooses the
profile by its name, like `cargo build --profile`:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    crate2nixConfig.cargoProfile = "release-lto";
  };
in
cargoNix.rootCrate.build
```

```bash
nix build -f Cargo.nix --arg crate2nixConfig '{ cargoProfile = "dev"; }' rootCrate.build
```

Choosing a profile turns profiles on. The default is `null`, which means:
`"release"` if `release = true` (the default), `"dev"` if `release = false`,
and profiles only apply if something else turns them on (see
[`applyCargoProfiles`](#applycargoprofiles)). `release` is a deprecated
argument of `Cargo.nix`: if you pass it, it wins over `cargoProfile`.

`cargoProfile` applies to the whole build. To change the settings of a single
package, use the `package` section of the profile, in `Cargo.toml` or in
[`cargoProfiles`](#changing-profiles-from-nix):

```nix
# crate2nix-config.nix
{
  cargoProfiles.release.package.image.opt-level = 3;
}
```

Setting `cargoProfiles` turns profiles on for the whole build, so the `[profile.*]`
sections of `Cargo.toml` then apply to all crates, see
[`applyCargoProfiles`](#applycargoprofiles).

To build one crate with a second profile, next to the normal build, override
the build:

```nix
cargoNix.rootCrate.build.override { cargoProfile = "dev"; }
```

Like `features`, this changes the profile of the whole dependency graph of
that build, and turns profiles on for it.

Which profile is used for which kind of build follows cargo:

| Build                                        | Profile                                                                            |
| :------------------------------------------- | :--------------------------------------------------------------------------------- |
| `build`                                      | the selected profile `P`                                                           |
| `runTests`, `testBuildOnly`, the test checks | `T`, the [profile of the tests](#the-profile-of-the-tests); `test` if `T` is `dev` |
| build scripts and proc-macros                | `P` (`T` in the test builds) with its `build-override` section applied             |

## The profile of the tests

`cargo build` builds with `dev` and `cargo test` with `test` (which inherits
from `dev`), unless you pass `--release` or `--profile`. crate2nix builds with
`release` by default, and so far built the tests with the same profile as the
crates, like `cargo test --release`.

The option `testCargoProfile` chooses the profile of the test builds
separately, like `cargo test --profile`:

```nix
# crate2nix-config.nix
{
  # Unoptimized tests with debug assertions and overflow checks, like
  # `cargo test`; `build` stays `release`.
  testCargoProfile = "test";
}
```

It applies to everything built for the tests: `runTests`, `testBuildOnly`,
the `tests`, `testTargets`, `doctests` and `clippy` (with `tests`) checks,
and `allWorkspaceMembersTestBuildOnly`. `"dev"` means `test`, as for
`cargoProfile`. The default `null` builds the tests with `cargoProfile`.
[`baseConfig = "0.16"`](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig)
sets `testCargoProfile = "test"`.

Like `cargoProfile`, choosing a profile turns profiles on, but only for the
test builds, unless [`applyCargoProfiles`](#applycargoprofiles) is set. A
build that chooses its profile itself (`.override { cargoProfile = …; }`)
uses it for its tests, too.

The test builds then share no crates with `build`, since they are built with
other flags: the dependencies of the tests are compiled a second time, as by
cargo.

## The profile of the benchmarks

Like `cargo bench`, crate2nix builds the
[benchmarks](/crate2nix/37_testing/40_examples_and_benches/) (`benchesBuild`
and the `benches` check) with the `bench` profile, which inherits from
`release`. The option `benchCargoProfile` chooses another one, like `cargo
bench --profile`:

```nix
# crate2nix-config.nix
{
  # A custom profile from Cargo.toml, e.g. with debug info for profilers.
  benchCargoProfile = "profiling";
}
```

As with `testCargoProfile`, a profile turns profiles on for the benchmarks,
also if they don't apply to `build` (see
[`applyCargoProfiles`](#applycargoprofiles)). So by default, the benchmarks
are built with the settings of the `bench` profile even if `build` is built
without profiles, and share no crates with it. `null` builds them as
`build`, with the profile of `cargoProfile`. Like cargo, the benchmarks
ignore `panic`: they always unwind.

The examples (`examplesBuild`) are built with the profile of `build`, as
`cargo build --examples` does; `testCargoProfile` applies to neither.

## `applyCargoProfiles`

The option `applyCargoProfiles` turns profiles on and off,
i.e. decides whether crates are built with the settings of the profile:

| `applyCargoProfiles`                                | Profiles apply                                                                                                                                                                                                                                                                                                                                                                                                               |
| :-------------------------------------------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `null` (default; `true` with `baseConfig = "0.16"`) | if you set `cargoProfile` or a non-empty `cargoProfiles`, `.cargo/config.toml` has `[profile.*]` settings that [`dotCargoConfig`](/crate2nix/32_configuring/70_cargo_config/) applies, or for a build with `.override { cargoProfile = …; }`; for the test builds also if you set [`testCargoProfile`](#the-profile-of-the-tests); for the benchmarks unless [`benchCargoProfile`](#the-profile-of-the-benchmarks) is `null` |
| `true`                                              | always, also to the `[profile.*]` sections of `Cargo.toml` alone                                                                                                                                                                                                                                                                                                                                                             |
| `false`                                             | never: `cargoProfile` then only chooses between `release` and `dev` builds                                                                                                                                                                                                                                                                                                                                                   |

When profiles don't apply, crates are built as by crate2nix versions without
profile support: crate2nix passes only `release` (from `release`, or from
the root profile of `cargoProfile`) and no profile flags to
`buildRustCrate`, so its defaults apply (`-C opt-level=3` for release
builds, `-C debuginfo=2` otherwise, one codegen unit).

To build with the `[profile.*]` sections of your `Cargo.toml` without
choosing a profile:

```nix
# crate2nix-config.nix
{
  applyCargoProfiles = true;
}
```

```bash
nix build -f Cargo.nix --arg crate2nixConfig '{ applyCargoProfiles = true; }' rootCrate.build
```

## `cargoProfileDefaults`

Cargo has defaults for the settings that a profile leaves out, e.g. 16
codegen units, and some of them differ from `buildRustCrate`'s. The
option `cargoProfileDefaults` decides which ones apply when
profiles apply:

* `false` (the default without a base config; `baseConfig = "0.16"` sets `true`): only
  the settings of the profile become flags, from `Cargo.toml` (including `inherits`,
  `package` and `build-override`), `cargoProfiles` and `.cargo/config.toml`. For
  settings that the profile leaves out, `buildRustCrate`'s defaults apply. The exception
  are `debug-assertions` and `overflow-checks`, which always follow the profile (see
  below).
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
# crate2nix-config.nix
{
  applyCargoProfiles = true;
  cargoProfileDefaults = true;
}
```

Leave it off if you add `rustc` flags yourself that need other settings, in
particular `-C lto` in `extraRustcOpts` (crate overrides,
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/) or a
`buildRustCrate` wrapper): LTO needs the LLVM bitcode of the dependencies,
and rustc rejects `-C lto` together with `-C embed-bitcode=no`. Better, set
`lto` in the profile, which works in both modes (see
[LTO and embedded bitcode](#lto-and-embedded-bitcode)).

`cargoProfileDefaults` has no effect when profiles don't apply.

## Setting the options

[`applyCargoProfiles`](/crate2nix/90_reference/30_options/#applycargoprofiles),
[`cargoProfileDefaults`](/crate2nix/90_reference/30_options/#cargoprofiledefaults),
[`cargoProfile`](/crate2nix/90_reference/30_options/#cargoprofile) and
[`cargoProfiles`](/crate2nix/90_reference/30_options/#cargoprofiles) are options of
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/#settings-of-the-whole-build),
not arguments of `Cargo.nix`. Set them for every import of `Cargo.nix` in
`crate2nix-config.nix`, next to it:

```nix
# crate2nix-config.nix
{
  cargoProfile = "release-small";
  cargoProfileDefaults = true;
}
```

Or set them for one import with the `crate2nixConfig` argument:

```nix
pkgs.callPackage ./Cargo.nix {
  crate2nixConfig = {
    cargoProfile = "release-small";
    cargoProfileDefaults = true;
  };
}
```

Both are modules and are merged: setting an option to different values in
both is a conflict, unless the file sets it with `lib.mkDefault`.

With [`tools.nix`](/crate2nix/20_generating/20_auto_generating/),
`appliedCargoNix` passes `crate2nixConfig` on to `Cargo.nix`. To build with
several profiles, use `.override` of its result, or call the result of
`generatedCargoNix` yourself:

```nix
let
  crate2nix-tools = pkgs.callPackage "${crate2nix}/tools.nix" { };
  profileSettings = {
    applyCargoProfiles = true;
    cargoProfileDefaults = true;
  };
  cargoNix = crate2nix-tools.appliedCargoNix {
    name = "my-project";
    src = ./.;
    crate2nixConfig = profileSettings;
  };
  # Another profile. `.override` replaces the `crate2nixConfig` argument, so
  # pass the other settings again.
  small = (cargoNix.override {
    crate2nixConfig = [ profileSettings { cargoProfile = "release-small"; } ];
  }).rootCrate.build;
  # Another profile, with generatedCargoNix.
  small' = (pkgs.callPackage (crate2nix-tools.generatedCargoNix {
    name = "my-project";
    src = ./.;
  }) { crate2nixConfig.cargoProfile = "release-small"; }).rootCrate.build;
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
      crate2nixConfig.applyCargoProfiles = true;
    };
  in
  {
    packages.default = cargoNix.rootCrate.build;
    # A second build with another profile.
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
  packages.default = (pkgs.callPackage ./Cargo.nix {
    crate2nixConfig.applyCargoProfiles = true;
  }).rootCrate.build;
  packages.small = (pkgs.callPackage ./Cargo.nix {
    crate2nixConfig.cargoProfile = "release-small";
  }).rootCrate.build;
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
| `rustflags`        | added to the `rustc` flags where cargo adds them: after `opt-level` and `debug`, before `debug-assertions` and `overflow-checks`. Cargo needs its unstable `profile-rustflags` feature for them; crate2nix applies them without checking that it is enabled                                                               |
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
not to tests, benchmarks, build scripts and proc-macros, which always unwind.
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
# crate2nix-config.nix
{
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

* [`crateOverrides`](/crate2nix/32_configuring/30_native_dependencies/) and
  [`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/): the
  profile's flags are passed in `extraRustcOpts` (and
  `extraRustcOptsForBuildRs` for build scripts). Flags that `crate2nixConfig`
  or a crate override appends come after the profile's flags and win, so you
  can still tweak single crates without changing `Cargo.toml`. A crate
  override that sets `extraRustcOpts` without appending to
  `attrs.extraRustcOpts` drops the profile's flags. A crate override can also
  set `codegenUnits`.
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
* [Feature unification](/crate2nix/32_configuring/20_feature_unification/): the
  profile doesn't affect features; with different profiles, the dependency
  derivations differ and aren't shared.
* Cross-compilation: `build-override` applies to everything built for the
  build platform (build scripts, proc-macros and their dependencies). The
  other settings apply to the crates built for the host platform.
* `release`: deprecated in favour of `cargoProfile`, but fully functional: it
  still selects `release` or `dev`, and if you pass it, it wins over
  `cargoProfile`. Unlike `cargoProfile`, it doesn't turn profiles on.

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
  `trim-paths`) aren't supported, except `rustflags`. Neither are settings that aren't in the
  [table above](#settings), and `lto` and `panic` in `build-override` and
  `package` sections (cargo rejects them there). crate2nix ignores them with
  a warning, e.g.
  `crate2nix: cargo profile setting profile.release.trim-paths is not applied by crate2nix, ignored.`,
  once per setting and profile, and only when profiles apply. The warning is
  for the profile that the build uses, so a setting inherited from another
  profile is named after the profile that inherits it. `incremental` is
  ignored without a warning.
* `CARGO_PROFILE_*` environment variables aren't read; use `cargoProfiles`
  instead. Profiles from `.cargo/config.toml` are merged in with
  [`dotCargoConfig`](/crate2nix/32_configuring/70_cargo_config/), before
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
