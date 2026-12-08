---
title: "crate2nixConfig: crates, tests and checks as a module"
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal: open for discussion]
Not approved, not released. A prototype of the core (options, merging,
per-crate layering of a few options, key validation) is on the branch
`crate2nix-config-prototype`; see [Prototype](#prototype). Everything else on
this page is a design to discuss, and names are suggestions. It replaces
[`crateConfig`](/crate2nix/30_building/35_crate_config/) (unreleased) and
gives the approved [checks](/crate2nix/30_building/50_checks/) and the
[workspace checks](https://github.com/nix-community/crate2nix/pull/578)
proposals their configuration.
:::

`crate2nixConfig` is one place to configure how the crates of a `Cargo.nix`
are compiled, how their tests run and which checks exist, as a module of the
nixpkgs module system:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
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

## Why

Today, everything that isn't a `Cargo.nix` argument is configured with
`.override` on a build or with crate overrides, and both have pitfalls:

* **`.override` loses sharing.** `build.override { features | crateOverrides |
  cargoProfile }` resolves and instantiates the member's whole dependency
  graph again, also for the dependencies it doesn't change. A flake with a
  few members and a test variant of each evaluates the same crates many
  times.
* **Crate overrides replace lists.** An override that returns
  `extraRustcOpts = [ … ]` drops the flags of the cargo profile and the
  rustflags of `.cargo/config.toml`, silently, unless it appends to
  `attrs.extraRustcOpts` by hand. The same goes for `buildInputs`.
* **Some settings in crate overrides are ignored.** `buildRustCrate` reads
  `useClippy` from its arguments before the crate overrides are applied
  (`nix/build-rust-crate/vendored/default.nix`), so `useClippy = true` in an
  override does nothing, without an error.
* **Test-only settings need a second `Cargo.nix`.** A fixture directory in
  the source of the tests only, or a flag for test builds only, is a crate
  override that must not reach `build`. Today that means importing
  `Cargo.nix` a second time with other `defaultCrateOverrides`, and calling
  `internal` functions to share anything
  ([#578](https://github.com/nix-community/crate2nix/pull/578)).
* **Lints are capped.** `Cargo.nix` doesn't carry `[lints]`, so
  `buildRustCrate` compiles local crates with `--cap-lints allow`: neither
  warnings nor clippy report anything.
* **Tests are configured next to the release binary.**
  `build.override { runTests = true; testInputs = …; }` returns a derivation
  that is the release build *and* depends on the tests. Which attribute is
  the deployable artifact and which one is a check depends on the arguments.

A declarative configuration, evaluated once, fixes these at the root: it
knows which crates each setting touches, it combines lists instead of
replacing them, it has explicit places for test-only and check settings, and
it rejects what it can't honour.

## Usage

### Configuring the crates of a project

```nix
# crate2nix-config.nix, next to Cargo.nix: picked up automatically.
{ pkgs, lib, ... }:
{
  # Every crate, dependencies included.
  allCrates.extraRustcOpts = [ "-C" "debuginfo=1" ];

  # The crates of the workspace: members and path dependencies.
  localCrates.env.GIT_REV = "nix";

  # One crate, all its versions.
  crates.my_cli.extraRustcOpts = [ "--cfg" "nix_build" ];

  # One version, as in `cargo pkgid`: `<name>@<version>`, partial versions
  # included.
  crates."ring@0.17".nativeBuildInputs = [ pkgs.perl ];
}
```

The file and the `crate2nixConfig` argument are both modules and are
**merged**, they don't replace each other. Lists concatenate, and
`lib.mkDefault`/`lib.mkForce` set priorities as in NixOS. The evaluated
config can be inspected:

```bash
nix eval -f Cargo.nix crate2nixConfig.crates --apply builtins.attrNames
```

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
    # Doctests for every library of the workspace.
    checks.doc.enable = lib.mkDefault true;
  };
  # Except for generated code.
  crates.my_bindings.capLints = "allow";
}
```

crate2nix doesn't set any of these by itself: without a
[base config](#base-configs-baseconfig), everything builds as with
crate2nix 0.15.

### Base configs: `baseConfig`

New defaults would change the derivations of every user, so crate2nix
keeps the defaults of 0.15 and offers newer ones as named, versioned
**base configs** that a project opts into:

```nix
# crate2nix-config.nix
{
  baseConfig = "0.16-workspace";
  # Any setting of the base config can still be changed:
  crates.my_bindings.capLints = "allow";
}
```

| `baseConfig`       | Settings                                                                                                                                                                                                                  |
| :----------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `null` (default)   | the defaults of crate2nix 0.15                                                                                                                                                                                            |
| `"0.16"`           | `applyCargoProfiles = true`, `cargoProfileDefaults = true` and `dotCargoConfig = true` (build like cargo); `localCrates.capLints = "warn"`; `localCrates.checks.tests.enable = true`; planned: `localCrates.lints = "cargo"` |
| `"0.16-workspace"` | `"0.16"` plus `featureUnification = "workspace"`: one feature resolution for all workspace members, which also lets them share one evaluation of their dependencies                                                   |

* **Priorities**: a base config's settings beat the defaults of the
  `Cargo.nix` arguments, every module beats the base config (also with
  `lib.mkDefault`), and arguments passed to `Cargo.nix` beat everything.
  (The base config defines its settings with priority 1200, between
  `lib.mkDefault`'s 1000 and `lib.mkOptionDefault`'s 1500.)
* **Frozen once released**: `"0.16"` means the same in crate2nix 0.17 and
  later. New defaults get a new name (`"0.17"`), so upgrading crate2nix
  doesn't change a build until its `baseConfig` changes. A setting that
  isn't ready when 0.16 is released, such as `lints = "cargo"`, goes into a
  later base config.
* Unknown names are an error that lists the known ones.

### Native dependencies

```nix
{ pkgs, ... }:
{
  crates.openssl-sys = {
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.openssl ];
  };
  crates.librocksdb-sys.env = {
    ROCKSDB_LIB_DIR = "${pkgs.rocksdb}/lib";
    ROCKSDB_STATIC = "0";
  };
}
```

`pkgs` is the package set the crate is built with: when cross-compiling, a
crate built for the build platform (a build script's dependency, a
proc-macro) gets the build platform's `openssl`. crate2nix evaluates the
modules once for the target's package set and, when cross-compiling, once
more for `pkgs.buildPackages`; see [Semantics](#evaluation).

### Settings for the crates that run during the build

Build scripts, proc-macros and their dependencies run on the build platform
while the other crates are compiled. `buildPlatform` gives them settings of
their own:

```nix
{
  # No debug info for the crates that run during the build, here a
  # proc-macro, also in a debug build of the workspace.
  crates.serde_derive.buildPlatform.extraRustcOpts = [ "-C" "debuginfo=0" ];

  # CPU-specific flags only for the crates of the target.
  localCrates.extraRustcOpts = [ "-C" "target-cpu=x86-64-v3" ];
}
```

`buildPlatform` applies after the settings for both roles. A crate that is
both a normal and a build dependency (e.g. `serde` used by a build script
and by the crate) is compiled twice when `buildPlatform` settings apply to
it; see [the caveat below](#build-platform-crates).

For optimization levels, use cargo's `build-override` in
[profiles](/crate2nix/30_building/60_profiles/) instead: `opt-level` in
`extraRustcOpts` is [rejected](#validation-and-warnings).

### A test that needs a database

Test settings are in two subtrees, so it is visible what recompiles:

* `test.build`: how the crate is compiled in the **test graph**, never for
  `build`;
* `test.run`: how the compiled tests **run**, which never recompiles them.

`test.run."*"` applies to all tests of a crate, `test.run.<kind>."*"` to the
tests of a kind (`lib`, `bins`, `integration`, `doc`) and
`test.run.<kind>.<target>` to one target:

```nix
{ pkgs, lib, ... }:
{
  crates.my_server.test = {
    # Fixtures in the test source only: changing them doesn't rebuild
    # `build`.
    build.src = lib.fileset.toSource {
      root = ./crates/my_server;
      fileset = ./crates/my_server;
    };

    run."*".env.RUST_LOG = "debug";
    run.lib."*".flags = [ "--skip" "slow" ];

    # The integration test `tests/api.rs`, with a PostgreSQL server in the
    # sandbox. nixpkgs' postgresqlTestHook starts it before the tests and
    # stops it after them.
    run.integration.api = {
      inputs = [ pkgs.postgresql pkgs.postgresqlTestHook ];
      env.PGDATABASE = "api_test";
      flags = [ "--test-threads=1" ];
    };
  };
}
```

Setup hooks such as `postgresqlTestHook` hook into `preCheck` and
`postCheck`. crate2nix's runner runs the tests in the `buildPhase` today;
this proposal moves them to the `checkPhase` with `runHook preCheck` and
`runHook postCheck`, so that such hooks work without glue. (Calling
`postgresqlStart` in `preRun` would work as well.)

When the sandbox isn't enough, a **runner** builds the derivation that runs
a test target. It gets a `runScript` that runs that one test exactly like
the default runner (the `CARGO_*` variables, `CARGO_BIN_EXE_<name>`, a
writable copy of the source, `flags`, `env`, `preRun`, `postRun`), and
returns any derivation, e.g. a NixOS VM test:

```nix
{ pkgs, ... }:
{
  crates.my_server.test.run.integration.e2e.runner =
    { runScript, testName, ... }:
    pkgs.testers.runNixOSTest {
      name = "my-server-${testName}";
      nodes.machine = {
        services.postgresql.enable = true;
        services.postgresql.ensureDatabases = [ "e2e" ];
      };
      testScript = ''
        machine.wait_for_unit("postgresql.service")
        machine.succeed("${runScript}")
      '';
    };
}
```

The runner's argument:

| Attribute         | Content                                                                                                     |
| :---------------- | :---------------------------------------------------------------------------------------------------------- |
| `runScript`       | an executable script that runs the test like the default runner, with everything it needs in its closure    |
| `testExecutable`  | the test executable in the test build (`tests/<name>-<hash>`)                                               |
| `testName`, `kind` | the target name and kind, as in [`tests.json`](/crate2nix/30_building/40_tests/#the-test-targets-file-testsjson) |
| `env`, `flags`, `inputs` | the merged `test.run` settings of the target                                                         |
| `src`             | the crate's source in the test graph (with `test.build.src`)                                                |
| `build`           | the crate's normal build                                                                                    |
| `testBinaries`    | the test build (`tests/`, `bin/`, `tests.json`)                                                             |
| `pkgs`            | the package set the crate is built with                                                                     |
| `defaultRunner`   | the default runner, to wrap it                                                                              |

The runner is a hook, not a feature for services: a database, a VM, a
Docker-less integration environment or a test on another machine are all
just runners.

### Checks in a flake

Checks are separate attributes, never part of the release build:

```nix
{
  outputs = { self, nixpkgs, crate2nix, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      cargoNix = pkgs.callPackage ./Cargo.nix {
        buildRustCrateForPkgs = crate2nix.tools.x86_64-linux.buildRustCrateForPkgs;
        crate2nixConfig = { lib, ... }: {
          localCrates.checks = {
            tests.enable = lib.mkDefault true;
            doc.enable = lib.mkDefault true;
            clippy.enable = lib.mkDefault true;
          };
          crates.my_bindings.checks.clippy.enable = false;
        };
      };
    in
    {
      packages.x86_64-linux.default = cargoNix.workspaceMembers.my_server.build;
      # { "my_server-tests" = …; "my_server-doc" = …; "my_server-clippy" = …; … }
      checks.x86_64-linux = cargoNix.checks;
    };
}
```

* `workspaceMembers.<m>.build` (and `rootCrate.build`) stays the deployable
  artifact: no config makes it run tests.
* `workspaceMembers.<m>.checks.<check>` are the enabled checks of a member:
  `tests` (all test targets with the default runner, in one derivation),
  `doc`, `clippy`, `fmt` and custom ones.
* `workspaceMembers.<m>.checks.testTargets.<kind>.<target>` runs one test
  target, with its runner: one derivation per target, e.g. to run them in
  parallel or to retry one.
* `cargoNix.checks` is the flat set for flakes: `"<member>-<check>"`, plus
  `"<member>-test-<kind>-<target>"` for the targets with a `runner` of their
  own (they are not part of `tests`, so that `tests` stays a sandbox
  check that needs no VM).
* The config decides which checks exist. Without any `checks` setting and
  without a base config, there are none, as in crate2nix 0.15;
  `baseConfig = "0.16"` enables `checks.tests` for the workspace members.

### Arguments of `Cargo.nix`

The arguments of `Cargo.nix` that only change how crates are resolved and
built are options, too, with the same names. A project can keep them in
`crate2nix-config.nix` instead of repeating them at every import:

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

* **An argument that is passed wins**, over every module and even over
  `lib.mkForce` (it is defined with priority 10). Whoever imports
  `Cargo.nix` has the last word.
* **Modules beat the defaults** of the arguments (which are defined with
  `lib.mkOptionDefault`), also with `lib.mkDefault`.
* Several modules merge as usual: lists concatenate (`rootFeatures`),
  `cargoProfiles`, `extraTargetFlags` and attribute sets of `dotCargoConfig`
  merge recursively, and conflicting single values are an error.
* `callPackage` always passes `pkgs.defaultCrateOverrides` for
  `defaultCrateOverrides`, so nixpkgs' crate overrides count as not
  passed; any other value counts as passed.
* `cargoNix.crate2nixConfig` shows the values in effect, e.g.
  `nix eval -f Cargo.nix crate2nixConfig.rootFeatures`.

The options: `rootFeatures`, `featureUnification`, `resolverVersion`,
`cargoProfile`, `cargoProfiles`, `applyCargoProfiles`,
`cargoProfileDefaults`, `targetFeatures`, `extraTargetFlags`,
`dotCargoConfig`, `localCratesSrc`, `localCratesFileset`,
`buildRustCrateForPkgs` and `defaultCrateOverrides`. Not options:

* `nixpkgs`, `pkgs`, `lib`, `stdenv`, `fetchurl`: the evaluation of the
  modules needs them (`pkgs` is a module argument).
* `crate2nixConfig`, `crate2nixConfigFile`: they choose the modules; use
  `imports` in a module for more.
* `crateConfig` (to be deprecated), `release` (deprecated, use
  `cargoProfile`), `strictDeprecation`.

A `crate2nix-config.nix` checked into a repository thus changes, e.g., the
features of every build that imports its `Cargo.nix` without passing
`rootFeatures`. That is the point of project defaults, but it means the file
is part of the build's inputs like `Cargo.toml`.

### Named variants (a later step)

The last legitimate use of `.override` is building a member with other
features or another profile. That could move into the config, too:

```nix
{
  variants.minimal = { features = [ ]; profile = "release-small"; };
}
```

giving `workspaceMembers.<m>.variants.minimal.build`, evaluated once and
shared across members. This is not part of this proposal's first step.

## Option reference

Every **layer** (`allCrates`, `localCrates`, `crates.<key>`) has the same
build options, plus `buildPlatform`, `test` and `checks`:

| Option                           | Type                         | Combined                         |
| :------------------------------- | :--------------------------- | :------------------------------- |
| `extraRustcOpts`                 | list of strings              | appended                         |
| `extraRustcOptsForBuildRs`       | list of strings              | appended                         |
| `extraLinkFlags`                 | list of strings              | appended                         |
| `buildInputs`                    | list of packages             | appended                         |
| `nativeBuildInputs`              | list of packages             | appended                         |
| `propagatedBuildInputs`          | list of packages             | appended                         |
| `patches`                        | list of paths                | appended                         |
| `env`                            | attribute set                | merged by name, most specific wins |
| `preConfigure`, `postConfigure`, `preBuild`, `postBuild`, `postInstall` | lines | concatenated |
| `capLints`                       | `null` or `"allow"` … `"forbid"` | most specific wins           |
| `lints`                          | `null`, `"cargo"` or a `[lints]` table | most specific wins     |
| `src`                            | `null` or a path             | most specific wins               |
| `overrideBuildRustCrateArgs`     | function or list of functions | all called, in layer order, last |
| `dropDependencies`               | bool (only `crates.<key>`)   | any                              |
| `buildPlatform`                  | the build options above      | applied after the layers         |
| `test.build`                     | the build options above      | applied in the test graph, last  |
| `test.run."*"`, `test.run.<kind>."*"`, `test.run.<kind>.<target>` | run options | see below |
| `checks.<name>.enable`           | `null` or bool               | most specific wins               |
| `checks.<name>.check`            | a check (`mkCheck`)          | for checks that aren't built in  |

Run options: `enable` (bool, most specific wins), `inputs` (appended), `env`
(merged), `flags` (appended), `preRun`/`postRun` (concatenated), `runner`
(most specific wins).

Top level:

| Option        | Content                                                    |
| :------------ | :--------------------------------------------------------- |
| `allCrates`   | every crate in `Cargo.nix`                                 |
| `localCrates` | workspace members and path dependencies                    |
| `crates`      | `crates.<name>` and `crates."<name>@<version>"`            |
| `warnings`    | extra warnings, printed when the config is used            |
| `baseConfig`  | pre-configured defaults, see [Base configs](#base-configs-baseconfig) |
| `rootFeatures`, `featureUnification`, `resolverVersion`, `cargoProfile`, `cargoProfiles`, `applyCargoProfiles`, `cargoProfileDefaults`, `targetFeatures`, `extraTargetFlags`, `dotCargoConfig`, `localCratesSrc`, `localCratesFileset`, `buildRustCrateForPkgs`, `defaultCrateOverrides` | the arguments of `Cargo.nix` with the same names, see [Arguments](#arguments-of-cargonix) |

The options carry descriptions, so `nixosOptionsDoc` can render this table
from the module, e.g. for crate2nix's docs.

## Semantics

### Evaluation

* The modules are evaluated with `lib.evalModules` **once per `Cargo.nix`
  call** and package set: once for the target's `pkgs`, and once more for
  `pkgs.buildPackages` only when cross-compiling (the `pkgs` module
  argument differs). Never per crate.
* The generated per-crate data (dependencies, features, targets) stays out
  of the module system. crate2nix resolves the evaluated config for each
  crate in plain Nix: it groups the `crates` keys by name once, and computes
  each crate's combined settings once per role (normal, build platform,
  test graph) on first use.
* Without a `crate2nixConfig` argument and without a `crate2nix-config.nix`,
  nothing is evaluated and every derivation stays as it is.
* A config that sets nothing for a crate leaves that crate's derivation as
  it is: crate2nix only adds attributes that a layer sets.
* With modules, the arguments that are options are read from the evaluated
  config (for the target's package set), before anything else: they decide
  the features and profiles that the graphs are built with. Without
  modules, the arguments are used directly.

### Precedence

For one crate, the layers apply in this order, from least to most specific:

1. `allCrates`
2. `localCrates` (if the crate is local)
3. `crates.<name>`
4. `crates."<name>@<partial version>"`, shorter versions first
   (`ring@0` < `ring@0.17` < `ring@0.17.8`)
5. for a crate built to run during the build: the `buildPlatform` blocks of
   1–4, in the same order
6. in the test graph: the `test.build` blocks of 1–4, in the same order.
   `test.build` applies to a crate in both roles; it has no
   `buildPlatform` block of its own.

Lists are appended in that order, so the more specific flags come later and
win where `rustc` lets the last flag win. For single values, the most
specific layer that sets one wins. Within one layer, the module system
merges the definitions of all modules (the file's first, then the
argument's), with `mkDefault`/`mkForce` priorities.

The `crateConfig` argument, if still used, applies before these layers;
`defaultCrateOverrides` (nixpkgs' crate overrides, or yours) apply after
them, inside `buildRustCrate`, as today. `overrideBuildRustCrateArgs`
functions run after the other settings of all layers.

### Keys

Keys of `crates` follow cargo's package-id syntax, which crate2nix's
[profile overrides](/crate2nix/30_building/60_profiles/) use as well
(`package.<name>@<version>`):

* `<name>`: every version of the package `<name>` (the name in `Cargo.toml`,
  with `-`).
* `<name>@<version>`: the versions that match a partial version, like
  `cargo pkgid ring@0.17`: every given part must be equal, a version
  without pre-release also matches pre-releases (`1.2.0` matches
  `1.2.0-alpha`), as in cargo's `PartialVersion::matches`.

Cargo accepts partial versions (checked with cargo 1.97: `serde@1`,
`serde@1.0` and `serde:1` resolve, `serde@1.0.219` doesn't when the lock file
has 1.0.229), so crate2nix does too. Cargo's legacy `name:version` form is
rejected with a hint to use `@`.

Static keys let crate2nix know, before building anything, which crates a
config touches (`internal.crate2nixConfigResolved.touches` in the
prototype). The test-graph reuse of
[#578](https://github.com/nix-community/crate2nix/pull/578) needs exactly
that: a crate of the test graph can reuse the build graph's derivation
unless a `test.build` block applies to it. A function-only API (`crate:
{ … }`) can't answer this without calling the function for every crate.

### Build-platform crates

crate2nix builds a crate that is both a normal dependency and a build-time
dependency once, if both uses get the same features and flags. With cargo's
resolver "2" and "3" (edition 2021 and later), crates built for the build
platform already get their own derivations, and `buildPlatform` settings
cost nothing extra. With resolver "1", the first `buildPlatform` setting
splits the build-time crates off into derivations of their own; the
derivations of crates the setting doesn't touch stay the same (same store
paths), only their evaluation is repeated.

Precedence differs from cargo's profiles here: cargo applies
`[profile.*.package.<name>]` after `build-override`, so a package setting
beats the build override, while this proposal applies all `buildPlatform`
blocks after all normal layers. See the [open questions](#open-questions).

## Validation and warnings

Errors stop the evaluation with all problems at once:

* **Unknown options**: the module system's own error, with suggestions.
* **Keys that name no crate**: checked against all crates in `Cargo.nix`,
  not only those in the evaluated graph, so a key for a crate of another
  member isn't an error; with suggestions:

  ```
  error: crate2nix: invalid crate2nixConfig:
    * `crates."dep@9"`: no version of `dep` in Cargo.nix matches `9`, it has 1.2.3.
    * `crates."depp"`: there is no crate `depp` in Cargo.nix. Did you mean `dep`?
  ```

* **Settings that aren't options**, each with a hint:

  | Setting                                         | Instead                                                        |
  | :---------------------------------------------- | :------------------------------------------------------------- |
  | `features`, `dependencies`, `buildDependencies` | `rootFeatures`, `Cargo.toml`; `dropDependencies` for a workspace-hack |
  | `crateName`, `version`, `edition`, `crateBin`, `procMacro`, `type` | they come from `Cargo.toml`; `crates."<name>@<version>"` for one version |
  | `release`, `codegenUnits`, `-C opt-level`, `-C codegen-units` in `extraRustcOpts` | [cargo profiles](/crate2nix/30_building/60_profiles/) |
  | `buildTests`, `useClippy`                       | `checks`                                                       |

  ```
  error: crate2nix: `crates.dep.features` is not an option of crate2nixConfig:
  crate2nix resolves the features of all crates before building them. Set the
  features of the workspace members with the `rootFeatures` argument, and those
  of dependencies in Cargo.toml.
  ```

* **Escape hatch**: `overrideBuildRustCrateArgs = attrs: { … }` changes any
  `buildRustCrate` argument, unchecked, as a crate override would. Its name
  says what it is.

**Warnings** point at settings that work but probably aren't meant:

* `-C target-cpu` or `-C target-feature` in `allCrates.extraRustcOpts` when
  cross-compiling: they reach the crates built for the build platform, too.
* Planned: `test.run` settings for a target that `tests.json` doesn't list
  (only known after the test build, so a warning in the test log), `checks`
  on a crate that isn't a workspace member.

## Compatibility and migration

Everything released in 0.15.0 keeps working unchanged:

* `build.override { features; crateOverrides; runTests = true|false;
  testCrateFlags; testInputs; testPreRun; testPostRun; }`;
* the `defaultCrateOverrides` argument of `Cargo.nix`.

They are not deprecated in the first step. `runTests = true` with
`testInputs` etc. stays the way to get "build and test in one derivation".

Unreleased, and reshaped by this proposal:

| Unreleased                                  | Proposal                                                           |
| :------------------------------------------ | :----------------------------------------------------------------- |
| `runTests` as a list, `"doc"`               | keep as `.override` sugar for the same kinds, or drop in favour of `checks`/`test.run.<kind>.enable` |
| `buildTests` attribute                      | keep: the test build itself (`checks.tests` runs it)               |
| `.override { cargoProfile }`                | `cargoProfile` argument, later `variants`                          |
| `crateConfig` argument, `crate-config.nix` (#550) | deprecated alias, see below                                  |
| JSON mode's `crateConfig` (#560)            | `crate2nixConfig` and `crate2nixConfigFile` for `lib/build-from-json.nix` |

### `crateConfig` and `crate-config.nix`

`crateConfig` existed as an ignored argument since 0.10.0; #550 gave it
meaning, unreleased. Two options:

1. **Preferred: a deprecated alias with a warning**, mapped onto the module:
   an attribute set becomes `allCrates` settings (the appended lists map 1:1,
   other attributes go into `allCrates.overrideBuildRustCrateArgs`), a
   function becomes `allCrates.overrideBuildRustCrateArgs`.
   `crate-config.nix` keeps being read, with a warning that names
   `crate2nix-config.nix`. Removed one release later.
2. **Revert to the released no-op** before the release. Simpler, but
   whoever uses master today loses the setting without a hint.

### `defaultCrateOverrides`

`pkgs.defaultCrateOverrides` stays, applied after the config inside
`buildRustCrate`, as today. It could also be offered as an importable
module, `crate2nix.modules.nixpkgsCrateOverrides`, that turns the entries
for crates present in `Cargo.nix` into `crates.<name>.overrideBuildRustCrateArgs`
(the names are static, so this keeps validation and sharing) together with
`defaultCrateOverrides = { }`. A curated module with real options for popular
`-sys` crates (appending inputs instead of replacing them) would be the
long-term fix, but means maintaining that list in crate2nix.

### Migrating

| Before                                                                 | After                                                  |
| :--------------------------------------------------------------------- | :----------------------------------------------------- |
| `defaultCrateOverrides = pkgs.defaultCrateOverrides // { foo = attrs: { buildInputs = [ pkgs.openssl ]; }; }` | `crates.foo.buildInputs = [ pkgs.openssl ];` |
| `foo = attrs: { extraRustcOpts = attrs.extraRustcOpts ++ [ "x" ]; }`    | `crates.foo.extraRustcOpts = [ "x" ];`                 |
| `crateConfig = { extraRustcOpts = [ "x" ]; }`                           | `allCrates.extraRustcOpts = [ "x" ];`                  |
| `crateConfig = crate: lib.optionalAttrs (crate.crateName == "workspace-hack") { dependencies = [ ]; buildDependencies = [ ]; }` | `crates.workspace-hack.dropDependencies = true;` |
| `build.override { runTests = true; testInputs = [ pkgs.jq ]; }`          | `crates.<m>.test.run."*".inputs = [ pkgs.jq ];` and `checks.tests` |
| second `Cargo.nix` import with test overrides                           | `crates.<m>.test.build.src = …;`                        |
| `useClippy = true` in a crate override (ignored)                       | `crates.<m>.checks.clippy.enable = true;`               |

## Relation to other proposals

* **[Checks](/crate2nix/30_building/50_checks/)** (approved): the check
  kinds, `mkCheck` and the check context stay. What changes is how checks
  are selected: by the config (`checks.<name>.enable`) and exposed as
  `workspaceMembers.<m>.checks.<name>` and `cargoNix.checks`. The
  `build.override { checks = [ … ]; }` form isn't implemented: it puts
  checks on the release build. `clippyArgs` becomes `checks.clippy.args`.
* **[Workspace checks, #578](https://github.com/nix-community/crate2nix/pull/578)**:
  `testCrateOverrides` becomes `crates.<name>.test.build` (with
  `overrideBuildRustCrateArgs` for anything else), `checkRustcOpts` becomes
  `localCrates.test.build.extraRustcOpts`. The test graph's reuse rule
  ("`testCrateOverrides` doesn't name it, `checkRustcOpts` doesn't apply to
  it") becomes "no `test.build` block applies to it", which the static keys
  answer.

## Alternatives considered

**Nested versions: `crates.<name>.<version>`.** Mixes option names and
versions in one attribute set (`crates.ring."0.17"` next to
`crates.ring.env`), so the module types get complicated and a typo in an
option name may look like a version. Package-id keys are cargo's syntax and
the one crate2nix's profiles already accept.

**A function-only API** (`crate: { … }`, like `crateConfig` and crate
overrides). Flexible, but opaque: no validation of crate names, no merging
of several sources, no option docs, and crate2nix can't tell which crates it
changes without calling it for every crate in every graph. Kept as the
escape hatch.

**Keeping `crateConfig`/`crate-config.nix` as the name.** `crateConfig` is
also the internal name of a crate's generated data in `default.nix`, it was
released as a no-op argument with other semantics, and "config" for a plain
set of `buildRustCrate` arguments undersells tests and checks.

**Other names**: `cargoNixConfig` (names the file, not the tool),
`crateSettings` (only crates), `settings` or `config` (too generic, `config`
clashes with nixpkgs' `config`). `crate2nixConfig` is greppable and matches
the file name and a future flake-parts option `perSystem.crate2nix.config`.

**Plain Nix merging instead of the module system.** Smaller, but every
feature the module system has (types, priorities, list merging, error
locations, docs) would have to be reinvented. The cost is
[measured](#measurements) and small.

**Evaluating per crate**, e.g. `evalModules` with the crate's data as a
module argument. That allows `config = crate: …` inside modules, but costs
an evaluation per crate and graph, the cost this proposal avoids.

**Role names.** `isHost`, `forHost`: cargo's "host" means the build
platform (`--host` artifacts run on the host running cargo), nixpkgs'
`hostPlatform` is the target's machine, so either reading is wrong for half
of the users. `buildOverride`, after cargo's `[profile.*.build-override]`:
familiar to cargo users, but reads like "override the build". `buildPlatform`
uses nixpkgs' term for where these crates run. `buildTime` or
`forBuildScripts` are other candidates.

**Test kind `integration` vs cargo's `tests`.** cargo's `--tests` selects
every target with `test = true`, unit tests included, and `test.run.tests`
reads twice. `integration` names what the files in `tests/` are.
`runTests` keeps `"tests"` for the same kind; `tests.json` keeps cargo's
`"test"`.

## Measurements

Evaluation cost on the generated `many_members` workspace
(`sample_projects/many_members`, resolver 2, path dependencies only), with
the nixpkgs of `flake.lock`, Nix 2.34. "master" is the `Cargo.nix` that
master generates; "none" is the prototype's `Cargo.nix` without config;
"neutral" adds a config that only sets test-run and check options
(`localCrates.checks`, and 20 `crates.member_<i>` entries with
`test.run."*"`, `test.run.lib."*"` and `test.run.integration.api`
submodules), so no derivation changes; "full" adds settings that change
derivations on top (`allCrates`, `localCrates`, 20 `crates.shared_<i>`
entries with `env` and `nativeBuildInputs`, a `name@version` key,
`buildPlatform` blocks), 42 crate entries in all. CPU time is the minimum
of three runs of `nix-instantiate --eval --strict` with `NIX_SHOW_STATS=1`,
including importing nixpkgs; function calls and thunks are exact.

| Workspace               | Evaluated                                 |                  master | prototype, no config        | + neutral config             | + full config                 |
| :---------------------- | :---------------------------------------- | ----------------------: | --------------------------: | ---------------------------: | ----------------------------: |
| 60 members, 103 crates  | the config alone (validation, resolution) |                       – | 55k calls                   | 200k calls                   | 242k calls                    |
| 60 members, 103 crates  | `workspaceMembers.member_0.build`         |    0.54 s, 0.19M calls | 0.54 s, 0.19M calls (+0.0%) | 0.64 s, 0.31M calls (+60%)   | 0.63 s, 0.44M calls (+130%)   |
| 60 members, 103 crates  | `allWorkspaceMembers`                     |    0.68 s, 0.52M calls | 0.76 s, 0.52M calls (+0.1%) | 0.81 s, 0.67M calls (+29%)   | 0.92 s, 0.80M calls (+55%)    |
| 60 members, 103 crates  | every `workspaceMembers.<m>.build`        |    2.98 s, 2.02M calls | 3.28 s, 2.03M calls (+0.4%) | 3.58 s, 2.17M calls (+7.4%)  | 3.54 s, 2.37M calls (+17%)    |
| 150 members, 303 crates | the config alone (validation, resolution) |                       – | 132k calls                  | 277k calls                   | 251k calls                    |
| 150 members, 303 crates | `workspaceMembers.member_0.build`         |    0.74 s, 0.27M calls | 0.74 s, 0.27M calls (+0.1%) | 0.83 s, 0.39M calls (+46%)   | 0.86 s, 0.55M calls (+102%)   |
| 150 members, 303 crates | `allWorkspaceMembers`                     |    2.42 s, 3.12M calls | 2.25 s, 3.12M calls (+0.0%) | 2.41 s, 3.29M calls (+5.4%)  | 2.67 s, 3.45M calls (+11%)    |
| 150 members, 303 crates | every `workspaceMembers.<m>.build`        |  55.05 s, 21.5M calls | 55.32 s, 21.6M calls (+0.3%) | 57.82 s, 21.8M calls (+1.4%) | 57.21 s, 22.4M calls (+4.3%)  |

Percentages are function calls relative to master. CPU times vary by about
10% between identical runs on the machine used (e.g. 0.10 to 0.13 s for
importing nixpkgs alone), so differences below that are noise; the function
call counts are exact.

* **Without a config, nothing changes**: +0.0 to +0.4% function calls (one
  check per crate whether there is a config). "The config alone" without
  modules is only evaluated when `cargoNix.crate2nixConfig` is inspected.
* **The module evaluation is a constant**: about 150k function calls, a few
  hundredths of a second, for 20 to 42 crate entries with test-target
  submodules, independent of how many members are evaluated. It shows as a
  large percentage for a single small member and as 1–5% for whole
  workspaces.
* **Per crate, the cost is a lookup**: each crate's combined settings are
  computed once per role and memoized. A first version of the prototype
  that combined the layers on every use cost 1.2M extra calls (+60%) for
  "every member" of the small workspace; memoizing brought that to +7%.
* **"Full" includes what the config asks for**: e.g. evaluating
  `pkg-config` for 20 crates' `nativeBuildInputs`, and derivations that
  differ from master's. It isn't overhead of the module system.
* **Arguments as options** (added after these measurements) add under 1,000
  function calls per `Cargo.nix` call with a config (e.g. 666.8k instead of
  665.9k for `allWorkspaceMembers` with the neutral config) and change
  nothing without one.

To reproduce: generate `Cargo.nix` for
`pkgs.callPackage ./sample_projects/many_members { }`, then
`NIX_SHOW_STATS=1 nix-instantiate --eval --strict -E '…allWorkspaceMembers.drvPath'`.

## Prototype

On the branch `crate2nix-config-prototype`:

* `crate2nix/templates/nix/crate2nix/config.nix`, included into `Cargo.nix`
  as `internal.crate2nixConfigLib`: the option skeleton with types and
  descriptions for everything on this page (layers, `buildPlatform`,
  `test.build`, `test.run`, `checks`, rejected settings), evaluation, key
  matching and validation, and the per-crate resolution.
* `Cargo.nix` arguments `crate2nixConfig` (a module or a list) and
  `crate2nixConfigFile ? ./crate2nix-config.nix` (`null` disables it, a
  missing file is ignored); the file's module and the argument merge.
  `cargoNix.crate2nixConfig` is the evaluated config.
* The arguments listed under [Arguments](#arguments-of-cargonix) as
  options: `Cargo.nix` binds its arguments as `@cargoNixArgs` to tell
  passed arguments from defaults, evaluates the modules once in a `let` and
  shadows the arguments with the config's values in a second `let`, so the
  rest of `Cargo.nix` is unchanged.
* Applied per crate, in `buildCrateDerivation`, after `crateConfig`:
  `extraRustcOpts`, `extraRustcOptsForBuildRs`, `extraLinkFlags`,
  `buildInputs`, `nativeBuildInputs`, `propagatedBuildInputs`, `patches`,
  `env`, `capLints`, `lints` (tables only), `src`, the hooks,
  `dropDependencies`, `overrideBuildRustCrateArgs`, with `buildPlatform`
  (splitting build-time crates off when needed) and `test.build` in the test
  graphs (`runTests`, `buildTests`, `workspaceBuiltRustCrates.test`).
* `baseConfig` with `"0.16"` and `"0.16-workspace"`.
* Validation of keys, rejected settings and profile flags; the
  cross-compilation warning.
* `generatedCargoNix` with `manifestsOnly` keeps `crate2nix-config.nix`.
* Tests: `crate2nix/templates/nix/crate2nix/tests/crate2nixConfig.nix` (unit
  tests) and `sample_projects/crate2nix_config` (built and run by
  `tests.nix`: the file alone, file and argument merged, the file disabled,
  `manifestsOnly`, `rootFeatures` from a module, a passed `rootFeatures`
  beating `lib.mkForce`, `baseConfig = "0.16-workspace"`).

Not in the prototype: `test.run`, runners, `checks` attributes and
`cargoNix.checks`, `lints = "cargo"` (needs `[lints]` in `Cargo.nix`),
`registryCrates`, JSON mode, the `crateConfig` alias, the flake-parts option.

## Open questions

* **`buildPlatform` precedence: does the crate or the role win?** When
  two layers set the same thing for a crate built for the build platform,
  which is more specific: naming the crate, or naming the role? With

  ```nix
  {
    allCrates.buildPlatform.capLints = "allow";
    crates.my_macros.capLints = "warn";
  }
  ```

  the local proc-macro `my_macros` gets `"allow"` with the order
  prototyped here (all `buildPlatform` blocks after all normal layers: the
  role wins), and `"warn"` with cargo's order (`[profile.*.package.<name>]`
  beats `[profile.*.build-override]`: the crate wins), which would apply the
  layers as `allCrates`, `allCrates.buildPlatform`, `localCrates`,
  `localCrates.buildPlatform`, `crates.<name>`,
  `crates.<name>.buildPlatform`, … For lists both settings apply, and the
  order only decides which flag comes last. Cargo's order is easier to
  explain ("the more specific crate key wins, the role refines its own
  key") and matches crate2nix's profiles; the prototype's order lets a
  blanket `allCrates.buildPlatform` win over crate settings that weren't
  written with the build platform in mind.
* **A layer for the crates that aren't local.** `allCrates` and
  `localCrates` can't express "every crate except mine", e.g.
  `capLints = "allow"` and `-C debuginfo=0` for all third-party crates
  while local crates keep debug info. Today that means setting it in
  `allCrates` and undoing it in `localCrates`, which works for single
  values but not for flags that have no "off" form. Two shapes:
  `registryCrates`, the crates from crates.io or another registry, which
  leaves out git dependencies (neither local nor from a registry), or
  `dependencyCrates`, every crate that isn't local (registry and git).
  `dependencyCrates` covers the use case without a gap; `registryCrates`
  would only matter for settings that depend on how a crate is fetched.
  Either way it is disjoint from `localCrates`, so it sits at the same
  level, between `allCrates` and `crates.<name>`.
* **Explicit file that doesn't exist**: the prototype ignores a missing
  `crate2nixConfigFile`, like the default. Now that `Cargo.nix` has its
  arguments as `@cargoNixArgs`, an explicitly passed missing file could be
  an error.
* **Arguments as options**: should a passed argument really beat
  `lib.mkForce` in the file (as prototyped), or should `mkForce` in the
  project's file win over callers? Should `rootFeatures` from several
  modules concatenate (as now) or replace?
* **Option suggestions**: the module system's "Did you mean" also suggests
  the hidden rejected options (`crates.dep.noSuchOption` → "did you mean
  `edition`?"). Acceptable, or declare them differently?
* **Size of `Cargo.nix`**: the module adds about 880 lines (with option
  descriptions) to every generated file. Alternatively `tools.nix` and the
  flake could ship it and `Cargo.nix` only pass the module through, at the
  cost of `Cargo.nix` no longer being self-contained.
* **JSON mode**: same arguments, evaluated the same way; its single graph
  makes `buildPlatform` and `test.build` cheaper to add there.
* **flake-parts**: `perSystem.crate2nix.config` as a `deferredModule`
  option, passed as `crate2nixConfig`.
