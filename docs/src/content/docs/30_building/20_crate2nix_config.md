---
title: "Configuring crates: crate2nixConfig"
description: One place to configure how the crates of a Cargo.nix are compiled, tested and checked.
---

`crate2nixConfig` is one place to configure how the crates of a `Cargo.nix`
are compiled, how their tests run and which checks exist, as a module of the
nixpkgs module system:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    # For the `clippy` check, see "Flakes and flake-parts".
    buildRustCrateForPkgs = crate2nix.tools.${system}.buildRustCrateForPkgs;
    crate2nixConfig = { pkgs, ... }: {
      crates.openssl-sys = {
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = [ pkgs.openssl ];
      };
      localCrates.extraRustcOpts = [ "-C" "debuginfo=1" ];
      crates.my_server.test.run.integration."*".inputs = [ pkgs.postgresql ];
      crates.my_server.checks.clippy.enable = true;
    };
  };
in
{
  packages.default = cargoNix.workspaceMembers.my_server.build;
  checks = cargoNix.checks;
}
```

The [`crate2nixConfig` option reference](/crate2nix/90_reference/30_options/) describes each option in detail.

## Why

Compared to `.override` on a build and to crate overrides, a
`crate2nixConfig`:

* **keeps sharing**: it is evaluated once for the whole `Cargo.nix`, while
  `build.override { features | crateOverrides | cargoProfile }` resolves and
  instantiates the member's whole dependency graph again, also for the
  dependencies it doesn't change.
* **combines lists instead of replacing them**: a crate override that returns
  `extraRustcOpts = [ … ]` drops the flags of the cargo profile and the
  rustflags of `.cargo/config.toml`, silently, unless it appends to
  `attrs.extraRustcOpts` by hand.
* **has places for test-only settings**, such as fixtures that only the tests
  see, without importing `Cargo.nix` a second time.
* **can apply `[lints]`** of `Cargo.toml` (`lints = "cargo"`). [By default](#base-configs-baseconfig),
  `buildRustCrate` compiles every crate with `--cap-lints allow`; `baseConfig = "0.16"`
  applies the `[lints]` of local crates and caps their lints at `warn`.
* **keeps checks apart from the release build**: tests and lints are
  derivations of their own.
* **rejects what it can't honour**, such as misspelled names.

## Usage

### Configuring the crates of a project

```nix
# crate2nix-config.nix, next to Cargo.nix: picked up automatically.
{ pkgs, lib, ... }:
{
  # Recommended: crate2nix's defaults of 0.16, see "Base configs" below.
  baseConfig = "0.16";

  # Every crate, dependencies included.
  allCrates.extraRustcOpts = [ "-C" "debuginfo=1" ];

  # The crates of the workspace: members and path dependencies.
  localCrates.env.GIT_REV = "nix";

  # Every other crate: from crates.io, other registries and git.
  dependencyCrates.capLints = "allow";

  # One crate, all its versions.
  crates.my_cli.extraRustcOpts = [ "--cfg" "nix_build" ];

  # One version, as in `cargo pkgid`: `<name>@<version>`, partial versions
  # included.
  crates."ring@0.17".nativeBuildInputs = [ pkgs.perl ];
}
```

The file and the `crate2nixConfig` argument are both modules and are
**merged**, they don't replace each other. For each crate, the layers that
apply to it (here `allCrates`, `localCrates` for local crates, and the
`crates` keys that match it) are merged like the definitions of one NixOS
option: lists concatenate, and two different values of a single setting are
a conflict that `lib.mkDefault` or `lib.mkForce` resolves, see
[Merging](/crate2nix/90_reference/40_crate2nix_config_semantics/#merging). The argument
takes a module or a list of modules. To use
another file, pass `crate2nixConfigFile`; `null` ignores
`crate2nix-config.nix`. A missing `crate2nix-config.nix` is fine, a missing
file that you pass is an error.

The merged settings of each crate can be inspected:

```bash
nix eval -f Cargo.nix 'crate2nixConfigCrates."my_cli@0.1.0".normal'
```

The `pkgs` of a module is the package set the crate is built with: when
cross-compiling, a crate built for the build platform (a build script's
dependency, a proc-macro) gets e.g. the build platform's `openssl` from
`buildInputs = [ pkgs.openssl ]`. crate2nix evaluates the
modules once for the target's package set and, when cross-compiling, once
more for `pkgs.buildPackages`; see [Semantics](/crate2nix/90_reference/40_crate2nix_config_semantics/#evaluation).

A layer can also be a module with arguments, inline or in a file of its own:

```nix
{
  localCrates = { pkgs, ... }: { buildInputs = [ pkgs.openssl ]; };
  crates.openssl-sys = ./openssl-sys.nix;
}
```

Layers get `pkgs`, `lib`, and `config` and `options` (those of the layer).
Other module arguments only reach the surrounding module.

### Defaults for local crates

Settings that should hold for the workspace unless a crate says otherwise
use `lib.mkDefault`:

```nix
{ lib, ... }:
{
  localCrates = {
    # [lints] and [workspace.lints] of Cargo.toml, and lints that fire.
    lints = lib.mkDefault "cargo";
    capLints = lib.mkDefault "warn";
    # Doctests for every library of the workspace (with crate2nix's
    # `buildRustCrate`, see "Flakes and flake-parts").
    checks.doctests.enable = lib.mkDefault true;
  };
  # Except for generated code.
  crates.my_bindings.capLints = "allow";
}
```

crate2nix doesn't set any of these by itself. Without a
[base config](#base-configs-baseconfig), they are off, as in crate2nix 0.15.

### Base configs: `baseConfig`

**We recommend `baseConfig = "0.16"` for every project**, in `crate2nix-config.nix` next
to `Cargo.nix`. It builds more like cargo and checks your tests. In an existing project,
adding it changes the derivations, so expect crates to be rebuilt, and check the settings
in the table below. The [option reference](/crate2nix/90_reference/30_options/#baseconfig) shows them, too, at
each option they change.

Building more like cargo (profiles, `.cargo/config.toml`, `[lints]`, checks)
changes the derivations of a project, so it is off by default, as in crate2nix
0.15. crate2nix offers newer defaults as named, versioned **base configs** that
a project opts into:

```nix
# crate2nix-config.nix
{
  baseConfig = "0.16";
  # Any setting of the base config can still be changed:
  crates.my_bindings.capLints = "allow";
}
```

| `baseConfig`     | Settings                                                                                                                                                                                                                                                                                                                                                                                                                    |
| :--------------- | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `null` (default) | none of the settings below                                                                                                                                                                                                                                                                                                                                                                                                  |
| `"0.16"`         | `applyCargoProfiles = true`, `cargoProfileDefaults = true`, `testCargoProfile = "test"` and `dotCargoConfig = true` (build like cargo); `featureUnification = "workspace"`; `localCrates.capLints = "warn"`; `localCrates.lints = "cargo"`; `localCrates.checks.tests.enable = true`; `buildRustCrateForPkgs` = [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/) (only without embedded library) |

The 0.16 base config also sets `skipNestedCrates = true`. If a parent crate reads files
from a nested crate, see [source filtering](/crate2nix/32_configuring/50_source_filtering/#nested-crates).

`featureUnification = "workspace"` resolves the features of all workspace
members together, like `cargo build --workspace`, which also lets them share
one evaluation of their dependencies. For a single package, it is the same as
`"package"`. If members must be built with only the features they need
themselves, set `featureUnification = "package"`, see
[Feature unification](/crate2nix/32_configuring/20_feature_unification/).

In [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode), base configs leave out what JSON mode can't
apply.

* **Priorities**: a base config's settings beat the defaults of the
  `Cargo.nix` arguments, every module beats the base config (also with
  `lib.mkDefault`), and arguments passed to `Cargo.nix` beat everything.
  (The base config defines its settings with priority 1200, between
  `lib.mkDefault`'s 1000 and `lib.mkOptionDefault`'s 1500.)
* **Frozen once released**: `"0.16"` means the same in crate2nix 0.17 and
  later. New defaults get a new name (`"0.17"`), so upgrading crate2nix
  doesn't change a build until its `baseConfig` changes. A setting that
  isn't ready when 0.16 is released goes into a later base config. This is about the
  choice of crate2nix's `buildRustCrate`, not its content: it comes with the crate2nix
  version you use, so fixes to it can change derivations.
* **crate2nix's `buildRustCrate`** needs nixpkgs 26.11, as `Cargo.nix` itself
  does (see [nixpkgs version](/crate2nix/90_reference/20_known_restrictions/#nixpkgs-version)
  for older ones), and ignores overlays that change `pkgs.buildRustCrate`. If
  you have one, set `buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;`.
* Unknown names are an error that lists the known ones.

### Shipped with crate2nix, or embedded

crate2nix's Nix library (`crate2nixConfig`'s options, base configs and
merging, reading `.cargo/config.toml`, resolving features, building the
crates) is embedded in every generated `Cargo.nix` by default, so that a
`Cargo.nix` works on its own, as with crate2nix 0.15. That costs about
7,000 lines per file.

A project can generate a `Cargo.nix` without it, which then contains only
its crates and settings (the `crate2nix_config` sample: about 220 lines
instead of about 7,400):

```bash
crate2nix generate --no-embed-lib
# or "embedLib": false in crate2nix-generate.json, or
# generatedCargoNix { embedLib = false; ... } in tools.nix
```

Such a `Cargo.nix` takes crate2nix's library as an argument:

```nix
pkgs.callPackage ./Cargo.nix {
  crate2nixLib = crate2nix.lib;  # crate2nix's flake
  # or: crate2nixLib = import "${crate2nix}/tools.nix" { inherit pkgs; };
}
```

* It builds the same derivations as a `Cargo.nix` that embeds the library
  of the same crate2nix version, with one exception: with `baseConfig = "0.16"`,
  it uses [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/),
  which an embedded library doesn't contain. Which base config it uses is up to the
  `crate2nixConfig` modules, as with an embedded library.
* The library comes with the crate2nix version the project uses
  (`crate2nixLib.cargoNixLib`, see `crate2nix/templates/nix/crate2nix/lib.nix`).
  The generated file checks its `interfaceVersion`: a library that can't
  build it is an error that says so. Apart from its arguments, the
  generated file is data: it passes its arguments, the members and the
  crates to the library's `cargoNix`, which returns its attributes. A
  `Cargo.nix` that embeds the library calls the same function.
* `appliedCargoNix` of `tools.nix` and the [flake-parts
  module](/crate2nix/30_building/30_flakes/#with-flake-parts) pass it automatically.
* **Default: the generator's library.** A crate2nix built with Nix knows
  the store path of its own library (`CRATE2NIX_LIB` at compile time) and
  writes it into the `Cargo.nix` as the default of `crate2nixLib`: the
  generated file then works on its own with the library of the crate2nix
  version that generated it, like an embedded one. That works while the
  path is in the store, e.g. on the machine that generated it, after
  substituting crate2nix, or for a `Cargo.nix` generated during the build
  (`generatedCargoNix`). When the path is missing (or the evaluation may
  not read it, as in a flake), the `Cargo.nix` fetches the library from the
  commit of the crate2nix that generated it, with `fetchTarball` from
  GitHub, pinned by its hash, so also in pure evaluation. For that,
  crate2nix must come from its flake (`nix run github:nix-community/crate2nix`,
  or the flake as an input) at a commit that is published in
  `nix-community/crate2nix`. One built in another way, e.g. from a checkout
  with uncommitted changes or with `default.nix` (without its `sourceInfo`
  argument), doesn't know its commit: evaluation then stops with an error
  that says what to pass. A crate2nix built with cargo writes no default.
* **For files kept in a repository** whose callers pass the library, leave
  the default out with `crate2nix generate --no-crate2nix-lib-default` or
  `"crate2nixLibDefault": false` in `crate2nix-generate.json`: the file
  then doesn't depend on which crate2nix build generated it (its
  regeneration check stays stable across commits of crate2nix) and refers
  to no store path that may be garbage-collected. Such a `Cargo.nix` always
  needs `crate2nixLib` passed.
* **For a repository that contains crate2nix**, e.g. vendored:
  `crate2nix generate --no-embed-lib --crate2nix-lib-path <dir>` makes the
  library in `<dir>` (with `lib.nix`) the default, a Nix path relative to
  the `Cargo.nix`, e.g. `../crate2nix/crate2nix/templates/nix/crate2nix`.
  crate2nix's own `Cargo.nix` and those of its sample projects use this.

### Settings of the whole build

Besides the layers and the [toolchain](/crate2nix/35_toolchains/10_choosing_a_toolchain/),
the config has options for how the whole `Cargo.nix`
resolves and builds its crates. A project keeps them in
`crate2nix-config.nix`, so that every import of its `Cargo.nix` uses them:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  rootFeatures = [ "default" "postgres" ];
  featureUnification = "workspace";
  cargoProfile = "release-lto";
  cargoProfiles.release-lto.debug = 1;
  dotCargoConfig = true;
}
```

The options: `rootFeatures`, `featureUnification`, `resolverVersion`,
`cargoProfile`, `testCargoProfile`, `cargoProfiles`, `applyCargoProfiles`,
`cargoProfileDefaults`, `targetFeatures`, `extraTargetFlags`,
`dotCargoConfig`, `localCratesSrc`, `localCratesFileset`,
`skipNestedCrates`, `buildRustCrateForPkgs` and `defaultCrateOverrides`, see
the
[option reference](/crate2nix/90_reference/30_options/#settings-of-the-whole-build).
By default, the resolver version is that of
`Cargo.toml`, and the sources of the local crates are the directories next to
`Cargo.nix`.

Five of them were arguments of `Cargo.nix` in 0.15 and still are:
`rootFeatures`, `targetFeatures`, `extraTargetFlags`,
`buildRustCrateForPkgs` and `defaultCrateOverrides`. The others are only
options: pass them to a single import with the `crate2nixConfig` argument,
e.g. `pkgs.callPackage ./Cargo.nix { crate2nixConfig.cargoProfile = "dev"; }`.

* **An argument that is passed wins**, over every module and even over
  `lib.mkForce` (it is defined with priority 10, `lib.mkForce` with 50).
  Only `toolchain` also applies to a passed `buildRustCrateForPkgs`.
* **Modules beat the defaults** (which are defined with
  `lib.mkOptionDefault`), also with `lib.mkDefault`.
* Several modules merge as usual: lists concatenate (`rootFeatures`),
  `cargoProfiles`, `extraTargetFlags` and attribute sets of `dotCargoConfig`
  merge recursively, and conflicting single values are an error.
* **Concatenate or replace**: the module system has both. Definitions of
  the same priority concatenate; a higher priority replaces the others:

  ```nix
  { lib, ... }:
  {
    rootFeatures = [ "postgres" ];               # added to other modules' features
    # rootFeatures = lib.mkForce [ "postgres" ]; # replaces them
    # rootFeatures = lib.mkAfter [ "postgres" ]; # added, at the end
  }
  ```

  The module system doesn't promise an order between the lists of
  different modules; `lib.mkBefore`/`lib.mkAfter` set one where it matters.
  A passed argument replaces all of them.
* `callPackage` always passes `pkgs.defaultCrateOverrides` for
  `defaultCrateOverrides`, so nixpkgs' crate overrides count as not
  passed; any other value counts as passed, also the overrides of the
  package set of `callPackage` when it differs from the `pkgs` argument:
  pass `defaultCrateOverrides` explicitly then.
* crate2nix's wrappers set `localCratesSrc` with a module of their own, with
  a priority weaker than `lib.mkDefault`: `appliedCargoNix` with
  `manifestsOnly` (1300), and the `default.nix` that `generatedCargoNix`
  writes with `manifestsOnly` (1400, a default that fails with a hint), also
  after `.override { crate2nixConfig = ...; }`. A module still sets it, also
  with `lib.mkDefault`.
  `appliedCargoNix` doesn't pass null arguments on (except
  `crate2nixConfigFile`); null values in `crate2nixConfig` apply.
* The deprecated `release` argument, passed, counts as setting
  `cargoProfile = null` with an argument's priority.
* `cargoNix.crate2nixConfig` shows the values in effect, e.g.
  `nix eval -f Cargo.nix crate2nixConfig.rootFeatures`.

The other arguments of `Cargo.nix` aren't options:

* `nixpkgs`, `pkgs`, `lib`, `stdenv`, `fetchurl`: the evaluation of the
  modules needs them (`pkgs` is a module argument).
* `crate2nixConfig`, `crate2nixConfigFile`: they choose the modules; use
  `imports` in a module for more. `crate2nixLib`: the library that
  evaluates them.
* `release` (deprecated, use `cargoProfile`), `strictDeprecation`.

A `crate2nix-config.nix` checked into a repository thus changes, e.g., the
features of every build that imports its `Cargo.nix` without passing
`rootFeatures`. That is the point of project defaults, but it means the file
is part of the build's inputs like `Cargo.toml`.

## Where to go next

Each topic has a page of its own:

* [Choosing features](/crate2nix/32_configuring/10_choosing_features/) and
  [feature unification](/crate2nix/32_configuring/20_feature_unification/)
* [Native dependencies and crate overrides](/crate2nix/32_configuring/30_native_dependencies/)
* [Build-platform and target crates](/crate2nix/32_configuring/40_build_platform_crates/):
  settings for build scripts and proc-macros, or only for the crates of the target
* [Source filtering](/crate2nix/32_configuring/50_source_filtering/),
  [cargo profiles](/crate2nix/32_configuring/60_profiles/) and
  [`.cargo/config.toml`](/crate2nix/32_configuring/70_cargo_config/)
* [The Rust toolchain](/crate2nix/35_toolchains/10_choosing_a_toolchain/)
* [Checks](/crate2nix/37_testing/10_checks/) and [tests](/crate2nix/37_testing/20_tests/)
* [Flakes and flake-parts](/crate2nix/30_building/30_flakes/)

The [option reference](/crate2nix/90_reference/30_options/) describes each option, and
[crate2nixConfig semantics](/crate2nix/90_reference/40_crate2nix_config_semantics/) how they
combine and are checked. Coming from `crateConfig`, crate overrides or `build.override`? See
[Compatibility and migration](/crate2nix/90_reference/50_compatibility/).
