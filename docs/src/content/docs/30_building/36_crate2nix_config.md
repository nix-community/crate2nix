---
title: "crate2nixConfig: crates, tests and checks as a module"
---

:::caution[Experimental: checks and test runs]
The options for checks (`checks.<name>`: `tests`, `doctests`, `clippy`,
`clippy.tests`) and for running tests (`test.run`, and `runTests` and
`testRunner` of the workspace members) are experimental: their names and
details may still change. The rest of `crate2nixConfig` is not.

This page started as the design of `crate2nixConfig` and still describes a
few parts that aren't implemented yet. They say so, and
[Implementation status](#implementation-status) lists what is implemented.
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
[Merging](#merging). The merged settings of each crate can be inspected:

```bash
nix eval -f Cargo.nix 'crate2nixConfigCrates."my_cli@0.1.0".normal'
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
    checks.doctests.enable = lib.mkDefault true;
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
  baseConfig = "0.16";
  # Any setting of the base config can still be changed:
  crates.my_bindings.capLints = "allow";
}
```

| `baseConfig`     | Settings                                                                                                                                                                                                                                                |
| :--------------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `null` (default) | the defaults of crate2nix 0.15                                                                                                                                                                                                                          |
| `"0.16"`         | `applyCargoProfiles = true`, `cargoProfileDefaults = true` and `dotCargoConfig = true` (build like cargo); `featureUnification = "workspace"`; `localCrates.capLints = "warn"`; `localCrates.lints = "cargo"`; `localCrates.checks.tests.enable = true` |

`featureUnification = "workspace"` resolves the features of all workspace
members together, like `cargo build --workspace`, which also lets them share
one evaluation of their dependencies. For a single package, it is the same as
`"package"`. If members must be built with only the features they need
themselves, set `featureUnification = "package"`, see
[Feature unification](/crate2nix/30_building/25_feature_unification/).

In [JSON mode](#json-mode), base configs leave out what JSON mode can't
apply.

* **Priorities**: a base config's settings beat the defaults of the
  `Cargo.nix` arguments, every module beats the base config (also with
  `lib.mkDefault`), and arguments passed to `Cargo.nix` beat everything.
  (The base config defines its settings with priority 1200, between
  `lib.mkDefault`'s 1000 and `lib.mkOptionDefault`'s 1500.)
* **Frozen once released**: `"0.16"` means the same in crate2nix 0.17 and
  later. New defaults get a new name (`"0.17"`), so upgrading crate2nix
  doesn't change a build until its `baseConfig` changes. A setting that
  isn't ready when 0.16 is released goes into a later base config.
* Unknown names are an error that lists the known ones.

### Shipped with crate2nix, or embedded

crate2nix's Nix library (`crate2nixConfig`'s options, base configs and
merging, reading `.cargo/config.toml`, resolving features, building the
crates) is embedded in every generated `Cargo.nix` by default, so that a
`Cargo.nix` works on its own, as with crate2nix 0.15. That costs about
6,300 lines per file.

A project can generate a `Cargo.nix` without it, which then contains only
its crates and settings (the `crate2nix_config` sample: 540 lines instead
of 6,830):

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
  of the same crate2nix version. Which base config it uses is up to the
  `crate2nixConfig` modules, as with an embedded library.
* The library comes with the crate2nix version the project uses
  (`crate2nixLib.cargoNixLib`, see `crate2nix/templates/nix/crate2nix/lib.nix`).
  The generated file checks its `interfaceVersion`: a library that can't
  build it is an error that says so. Apart from its arguments, the
  generated file is data: it passes its arguments, the members and the
  crates to the library's `cargoNix`, which returns its attributes. A
  `Cargo.nix` that embeds the library calls the same function.
* `appliedCargoNix` of `tools.nix` and the [flake-parts
  module](#with-flake-parts) pass it automatically.
* **Default: the generator's library.** A crate2nix built with Nix knows
  the store path of its own library (`CRATE2NIX_LIB` at compile time) and
  writes it into the `Cargo.nix` as the default of `crate2nixLib`: the
  generated file then works on its own with the library of the crate2nix
  version that generated it, like an embedded one. That works while the
  path is in the store, e.g. on the machine that generated it, after
  substituting crate2nix, or for a `Cargo.nix` generated during the build
  (`generatedCargoNix`). When the path is missing (or the evaluation may
  not read it), evaluation stops with an error that says what to pass. A
  crate2nix built with cargo writes no default.
* **For files kept in a repository**, leave the default out with
  `crate2nix generate --no-crate2nix-lib-default` or
  `"crate2nixLibDefault": false` in `crate2nix-generate.json`: the file
  then doesn't depend on which crate2nix build generated it (its
  regeneration check stays stable) and refers to no store path that may be
  garbage-collected. Such a
  `Cargo.nix` always needs `crate2nixLib` passed.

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

  # CPU-specific flags for your own crates (also for your proc-macros; the
  # planned `targetPlatform` below leaves those out).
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

### Settings for the crates of the target

:::caution[Proposal]
Not implemented yet: `targetPlatform` is planned, and setting it is an error
for now. This section describes it as if it existed.
[Until then](#without-targetplatform) shows what works today.
:::

`targetPlatform` is the counterpart of `buildPlatform`: its settings apply to
all crates except those that run during the build. Every crate is compiled for
exactly one of the two roles at a time, also when you don't cross-compile.
Proc-macros [always](#proc-macro-workspace-members) have the `buildPlatform`
role.

Use it for flags or a toolchain that build scripts and proc-macros can't be
compiled with. For example, [Kani](https://github.com/model-checking/kani) and
[Miri](https://github.com/rust-lang/miri) compile the crates of the target with
a `rustc` driver of their own, while proc-macros and build scripts must stay
ordinary libraries and programs that run during the build:

```nix
# `kaniRustc`: a package with Kani's compiler driver as `bin/rustc`, based on
# the same version of rustc that builds the other crates.
{
  allCrates.targetPlatform = {
    extraRustcOpts = [ "--cfg=kani" ];
    overrideBuildRustCrateArgs = _: { rust = kaniRustc; };
  };
}
```

Proc-macros, build dependencies and everything they depend on keep the plain
`rustc`, without the flag, and their derivations stay the same.

`targetPlatform` works in every layer, e.g. for CPU-specific flags that reach
neither your proc-macros nor the dependencies of your build scripts:

```nix
{
  localCrates.targetPlatform.extraRustcOpts = [ "-C" "target-cpu=x86-64-v3" ];
}
```

What to know:

* **Both compilers must be the same version of `rustc`.** The compiler of the
  target crates loads the proc-macros and links build scripts with the build
  dependencies, which the plain `rustc` compiled. With another version, it fails
  with error E0514 ("compiled by an incompatible version of rustc"). Build all
  crates with the toolchain that the driver is based on (`buildRustCrateForPkgs`)
  and set only the driver in `targetPlatform`.
* **Build scripts belong to their crate.** The `build.rs` of a target crate is
  compiled in the derivation of that crate. `targetPlatform.extraRustcOpts`
  doesn't reach it (`extraRustcOptsForBuildRs` does), but a `rust` set with
  `overrideBuildRustCrateArgs` compiles it, too. So `kaniRustc` must also be
  able to compile an ordinary program that runs during the build.
* **Checks and test builds use these settings, too.** For Kani or Miri, import
  `Cargo.nix` a second time with this config, so that the normal builds and
  checks stay as they are. The `clippy` check compiles the member itself with
  `clippy-driver`, which must match the version of `rustc` as well.
* **Crates in both roles** are compiled twice, as with `buildPlatform`; see
  [the caveat below](#build-platform-crates).

<!-- markdownlint-disable MD033 -->
<details>
<summary>Why the names <code>buildPlatform</code> and <code>targetPlatform</code>?</summary>

The two roles have different names in other tools:

|                 | Runs during the build | What you build             |
| :-------------- | :-------------------- | :------------------------- |
| crate2nixConfig | `buildPlatform`       | `targetPlatform` (planned) |
| cargo           | host                  | target                     |
| nixpkgs         | `buildPlatform`       | `hostPlatform`             |
| Bazel, Buck2    | execution platform    | target platform            |

`buildPlatform` is nixpkgs' term. Cargo's "host" for the same role would be
misleading in Nix code, where the host is the platform that the result runs on.

`targetPlatform` agrees with cargo (`cargo build --target`), Bazel and Buck2.
The drawback: in nixpkgs, `targetPlatform` is the platform that a *compiler*
generates code for, which has no meaning for an ordinary crate.

The other candidates:

* `hostPlatform` is correct in nixpkgs' terms, but cargo calls the build machine
  the host, so cargo users would read it as the opposite role.
* `target` can be mistaken for a cargo target (library, binary, test).
* `runtimePlatform` clashes with neither, but no other tool uses it, and
  proc-macros and build scripts run, too.

Both names stand for a role rather than a machine: without cross-compiling, the
platforms are the same, but each crate still gets only the settings of its role.

</details>
<!-- markdownlint-enable MD033 -->

#### Proc-macro workspace members

This is part of the proposal and changes `buildPlatform`, too. A proc-macro
always runs during the build, so a crate with a proc-macro library always gets
the `buildPlatform` role, with everything it depends on, also if you build it
directly: in `workspaceMembers.<macro>.build`, `rootCrate.build`,
`allWorkspaceMembers`, the test builds and the checks. Cargo also builds a
proc-macro library for the host, even with `cargo build -p <macro> --target …`.

Today, a proc-macro only has this role where another crate uses it. If you build
it directly, it counts as a crate of the target:

* `buildPlatform` settings don't apply to it.
* It is compiled with `-C panic=abort` if the profile sets that, which cargo
  never does for proc-macros.
* When cross-compiling, it is built for the target, where no compiler can load it
  on the build machine.

What changes compared to today:

* The direct build is the same derivation that the crates which use the macro
  get, if the macro and its dependencies have the same features.
* When cross-compiling, proc-macro members are built for the build platform, so
  that their tests can run there.
* When not cross-compiling, the direct build changes only where the roles differ:
  with `buildPlatform` settings, with `build-override` or `panic = "abort"` in the
  [profile](/crate2nix/30_building/60_profiles/), or if its dependencies have
  other features for the build platform (resolver "2" and "3"). The `build` of
  other crates stays the same.
* In its test build, the dev-dependencies get the `buildPlatform` role as well. If
  the roles differ, they are compiled once more for these tests. With
  `featureUnification = "workspace"`, the features that they enable also count for
  the build platform's crates in the test builds of other members, as with cargo.

Three differences to cargo remain, the first two because crate2nix builds a whole
package in one derivation, with one set of dependencies:

* **Integration tests**: cargo compiles the unit tests and documentation tests of
  a proc-macro for the host, but the files in `tests/` for the target. Here, all of
  them get the `buildPlatform` role, so `targetPlatform` can't set options for
  them. Settings in `test.build` apply in both roles. (Today, integration tests
  and binaries that use the macro of their own package don't compile with
  crate2nix at all.)
* **Binaries** in the same package as a proc-macro: cargo builds them for the
  target. Here, they get the `buildPlatform` role, too. When cross-compiling,
  crate2nix warns that they are built for the build platform; move them to a
  package of their own.
* **Profiles**: cargo leaves out the profile's `build-override` section for a
  proc-macro that is built directly, but not for its dependencies. crate2nix
  applies it to both, so that the macro isn't compiled twice.

#### Without `targetPlatform`

Set the target's settings for all crates and reset them in `buildPlatform` with
`lib.mkForce`. With `Cargo.nix`, this gives the same derivations, except for
proc-macro workspace members that are [built
directly](#proc-macro-workspace-members): these get the target's settings. In JSON
mode, all proc-macros and the crates that depend on them get other derivations,
with the same flags:

```nix
{ lib, ... }:
{
  allCrates = {
    extraRustcOpts = [ "--cfg=kani" ];
    overrideBuildRustCrateArgs = _: { rust = kaniRustc; };
    buildPlatform = {
      extraRustcOpts = lib.mkForce [ ];
      overrideBuildRustCrateArgs = lib.mkForce [ ];
    };
  };
}
```

`lib.mkForce [ ]` drops what any layer sets for these crates, including
`test.build`, not only the target's settings. Repeat a setting that a crate needs
in both roles for that crate, also with `lib.mkForce`, e.g. for
`crates.foo.extraRustcOpts = [ "x" ]`:

```nix
{ lib, ... }:
{
  crates.foo.buildPlatform.extraRustcOpts = lib.mkForce [ "x" ];
}
```

### Workspace-hack crates

[cargo-hakari](https://docs.rs/cargo-hakari) adds a "workspace-hack" crate to
a workspace. It has no code of its own, only dependencies on many crates of
the workspace's dependency graph, with the features that any member enables,
and all members depend on it. For cargo, that makes every member build its
dependencies with the same features.

crate2nix has already resolved the features of every crate when it calls
`buildRustCrate`, taking the workspace-hack's dependencies into account. The
workspace-hack's own dependencies add nothing to that, but through them every
member depends on all crates that the workspace-hack depends on, also those
that the member does not use, so building one member builds all of them.
Drop them with `dropDependencies`:

```nix
# crate2nix-config.nix
{
  crates.workspace-hack.dropDependencies = true;
}
```

Use the name of your workspace-hack crate. The features of the other crates
stay the ones resolved with the workspace-hack's dependencies. To build each
dependency only once for all members, also consider
[`featureUnification = "workspace"`](/crate2nix/30_building/25_feature_unification/).

### A test that needs a database

Experimental, like all of `test.run`.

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
    # Fixtures in the test source only: the tests are compiled from it and
    # run in a writable copy of it, and changing it doesn't rebuild `build`.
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
`postCheck`. The checks run the tests in the `checkPhase` with `runHook
preCheck` and `runHook postCheck`, so such hooks work without glue
(`runTests` still runs them in the `buildPhase`). As the tests of a check
run in one derivation, the `inputs` of any target are inputs of all of
them, and setup hooks apply to all. (Calling `postgresqlStart` in `preRun`
would work as well.)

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

| Attribute                | Content                                                                                                          |
| :----------------------- | :--------------------------------------------------------------------------------------------------------------- |
| `runScript`              | an executable script that runs the test like the default runner, with everything it needs in its closure         |
| `testExecutable`         | the test executable in the test build (`tests/<name>-<hash>`)                                                    |
| `testName`, `kind`       | the target name and kind, as in [`tests.json`](/crate2nix/30_building/40_tests/#the-test-targets-file-testsjson) |
| `env`, `flags`, `inputs` | the merged `test.run` settings of the target                                                                     |
| `src`                    | the crate's source in the test graph (with `test.build.src`)                                                     |
| `build`                  | the crate's normal build                                                                                         |
| `testBinaries`           | the test build (`tests/`, `bin/`, `tests.json`)                                                                  |
| `pkgs`                   | the package set the crate is built with                                                                          |
| `defaultRunner`          | the default runner, to wrap it                                                                                   |

The runner is a hook, not a feature for services: a database, a VM, a
Docker-less integration environment or a test on another machine are all
just runners.

### Checks in a flake

Experimental, like all of `checks`.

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
            doctests.enable = lib.mkDefault true;
            clippy.enable = lib.mkDefault true;
          };
          crates.my_bindings.checks.clippy.enable = false;
        };
      };
    in
    {
      packages.x86_64-linux.default = cargoNix.workspaceMembers.my_server.build;
      # { "my_server-tests" = …; "my_server-doctests" = …; "my_server-clippy" = …; … }
      checks.x86_64-linux = cargoNix.checks;
    };
}
```

* `workspaceMembers.<m>.build` (and `rootCrate.build`) stays the deployable
  artifact: no config makes it run tests.
* `workspaceMembers.<m>.checks.<check>` are the enabled checks of a member:
  `tests` (all test targets with the default runner, in one derivation),
  `doctests`, `clippy`, `clippyTests` (with `checks.clippy.tests`), `fmt`
  and custom ones.
* `workspaceMembers.<m>.checks.testTargets.<kind>.<target>` runs one test
  target, with its runner: one derivation per target, e.g. to run them in
  parallel or to retry one.
* `cargoNix.checks` is the flat set for flakes: `"<member>-<check>"`, plus
  `"<member>-test-<kind>-<target>"` for the targets with a `runner` of their
  own (they are not part of `tests`, so that `tests` stays a sandbox
  check that needs no VM).
* `cargoNix.allWorkspaceMembersChecks.checks` are the same derivations as
  `cargoNix.checks`, evaluated together, which is much faster for a
  workspace with many members if all checks are evaluated anyway, e.g. by
  `nix flake check`; see
  [Checking all workspace members](/crate2nix/30_building/10_building_binaries/#checking-all-workspace-members).
* The config decides which checks exist. Without any `checks` setting and
  without a base config, there are none, as in crate2nix 0.15;
  `baseConfig = "0.16"` enables `checks.tests` for the workspace members.

### With flake-parts

crate2nix's flake exports a flake-parts module, `perSystem.crate2nix`:

```nix
{
  inputs.crate2nix.url = "github:nix-community/crate2nix";

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.crate2nix.flakeModules.default ];
      perSystem = { config, ... }: {
        crate2nix = {
          cargoNix = ./Cargo.nix;
          # A deferred module: definitions from several flake modules merge.
          config = { pkgs, ... }: {
            baseConfig = "0.16";
            crates.openssl-sys.buildInputs = [ pkgs.openssl ];
          };
          # Other arguments of Cargo.nix; they win over `config`.
          args = { };
        };
        packages.default = config.crate2nix.cargoNixResult.rootCrate.build;
      };
    };
}
```

`cargoNixResult` is `Cargo.nix` called with `config` as `crate2nixConfig`
(only if it has definitions, so that no modules are evaluated otherwise),
`args`, and crate2nix's library if the `Cargo.nix` takes one. `cargoNix`
can also be the result of `generatedCargoNix`.

The module can also fill the flake's packages, off by default:

```nix
perSystem = {
  crate2nix.packages.enable = true; # packages.<member>, packages.default
};
```

`packages.<member>` is each workspace member's `build`; `packages.default`
is the root crate's, or `allWorkspaceMembers` in a workspace without one.
`crate2nix.checks.enable = true` fills the flake's `checks` with
`cargoNix.checks`, the [checks](#checks-in-a-flake) that `config` enables
(e.g. the tests with `baseConfig = "0.16"`), also off by default.

### Settings of the whole build

Besides the layers, the config has options for how the whole `Cargo.nix`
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
`cargoProfile`, `cargoProfiles`, `applyCargoProfiles`,
`cargoProfileDefaults`, `targetFeatures`, `extraTargetFlags`,
`dotCargoConfig`, `localCratesSrc`, `localCratesFileset`,
`skipNestedCrates`, `buildRustCrateForPkgs` and `defaultCrateOverrides`, see
the
[option reference](#option-reference). Their defaults are those of crate2nix
0.15 (or of a [base config](#base-configs-baseconfig)), e.g. the resolver
version of `Cargo.toml` and the directories next to `Cargo.nix` as the
sources of the local crates.

Five of them were arguments of `Cargo.nix` in 0.15 and still are:
`rootFeatures`, `targetFeatures`, `extraTargetFlags`,
`buildRustCrateForPkgs` and `defaultCrateOverrides`. The others are only
options: pass them to a single import with the `crate2nixConfig` argument,
e.g. `pkgs.callPackage ./Cargo.nix { crate2nixConfig.cargoProfile = "dev"; }`.

* **An argument that is passed wins**, over every module and even over
  `lib.mkForce` (it is defined with priority 10). Whoever imports
  `Cargo.nix` has the last word.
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
  `crate2nixConfigFile`): set an option to null with `lib.mkForce null`.
* The deprecated `release` argument, passed, counts as setting
  `cargoProfile = null` with an argument's priority.
* Passed arguments have priority 10: they beat `lib.mkForce` (50), only a
  module with a priority below 10 beats them.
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

Every **layer** (`allCrates`, `localCrates`, `dependencyCrates`, `crates.<key>`) has the same
build options, plus `buildPlatform`, `targetPlatform` (planned), `test` and
`checks`:

| Option                                                                  | Type                                   | Combined                                                     |
| :---------------------------------------------------------------------- | :------------------------------------- | :----------------------------------------------------------- |
| `extraRustcOpts`                                                        | list of strings                        | appended                                                     |
| `extraRustcOptsForBuildRs`                                              | list of strings                        | appended                                                     |
| `extraLinkFlags`                                                        | list of strings                        | appended                                                     |
| `buildInputs`                                                           | list of packages                       | appended                                                     |
| `nativeBuildInputs`                                                     | list of packages                       | appended                                                     |
| `propagatedBuildInputs`                                                 | list of packages                       | appended                                                     |
| `patches`                                                               | list of paths                          | appended                                                     |
| `env`                                                                   | attribute set                          | merged by name; a variable set to different values conflicts |
| `preConfigure`, `postConfigure`, `preBuild`, `postBuild`, `postInstall` | lines                                  | concatenated                                                 |
| `capLints`                                                              | `null` or `"allow"` … `"forbid"`       | single value                                                 |
| `lints`                                                                 | `null`, `"cargo"` or a `[lints]` table | single value                                                 |
| `src`                                                                   | `null` or a path                       | single value                                                 |
| `overrideBuildRustCrateArgs`                                            | function or list of functions          | all called, in layer order, last                             |
| `dropDependencies`                                                      | bool (only `crates.<key>`)             | any                                                          |
| `skipNestedCrates`                                                      | `null` or bool (only `crates.<key>`)   | single value; `null`: the option of the whole build          |
| `buildPlatform`                                                         | the build options above                | merged for crates built for the build platform               |
| `targetPlatform` ([planned](#settings-for-the-crates-of-the-target))    | the build options above                | merged for all other crates                                  |
| `test.build`                                                            | the build options above                | merged in the test graph                                     |
| `test.run."*"`, `test.run.<kind>."*"`, `test.run.<kind>.<target>`       | run options                            | see below                                                    |
| `test.manifestDirInStore`                                               | bool, default `true`                   | single value                                                 |
| `checks.<name>.enable`                                                  | `null` or bool                         | single value                                                 |
| `checks.clippy.args`                                                    | list of strings                        | replaced by a definition, concatenated                       |
| `checks.clippy.tests`                                                   | bool                                   | single value                                                 |
| `checks.<name>.check`                                                   | a check (`mkCheck`)                    | for checks that aren't built in                              |

"Single value": different values in the layers that apply to a crate are a
conflict unless a priority decides, see [Merging](#merging).

`lints`: `"cargo"` takes the `[lints]` of the crate's `Cargo.toml` (with
`lints.workspace = true` resolved from the workspace), which `crate2nix
generate` writes into `Cargo.nix` (and the JSON output) for local crates;
only its `rust` and `clippy` lints apply, as cargo passes only these to
`rustc`. A table has the structure of `[lints]`
(`{ rust.unsafe_code = "forbid"; clippy.all = { level = "warn"; priority = -1; }; }`);
tables of several layers merge by tool and lint. `buildRustCrate` turns
the lints into `rustc` flags; with lints and `capLints = null`, it doesn't
cap them, so `deny` lints fail the build. `"0.16"` caps them at `"warn"`.

`test.manifestDirInStore`: whether the tests of a local crate are compiled
with `CARGO_MANIFEST_DIR` set to the crate's directory in its source in the
store, which still exists when they run (`env!("CARGO_MANIFEST_DIR")`), see
[Fixtures and `CARGO_MANIFEST_DIR`](/crate2nix/30_building/40_tests/#fixtures-and-cargo_manifest_dir).
With `false`, it is the build directory, as in crate2nix 0.15. It changes only
the test build of the crate, and doesn't apply in JSON mode.

Run options: `enable` (`null` or bool), `inputs` (appended), `env` (merged
by name), `flags` (appended), `preRun`/`postRun` (concatenated), `runner`
(single value, planned). Across the layers that apply to a crate, they
merge like the settings. For a target, `test.run."*"`, `test.run.<kind>."*"`
and `test.run.<kind>.<target>` combine from the general to the specific:
the most specific `enable` that isn't `null` and the most specific value
of each variable of `env` win, lists and lines come in that order. With
no `enable`, a check runs all tests of its kinds (`tests`: `lib`, `bins`
and `integration`; `doctests`: `doc`); a check never runs other kinds. `flags`
go to the test executables, for `doc` as `rustdoc --test-args`; `preRun`
and `postRun` run around each test executable, in a subshell with `env`.
The targets are named as in `tests.json`; `doc` has one, the library.
Priorities belong on single options (`test.run."*".flags = lib.mkDefault
[ … ]`): as for submodules in NixOS, a priority on a block
(`test.run = lib.mkDefault { … }`, or on a target) applies to the whole
block, which a definition with a higher priority replaces.

Top level:

| Option                                                                                                                                                                                                                                                                                                       | Content                                                               |
| :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :-------------------------------------------------------------------- |
| `allCrates`                                                                                                                                                                                                                                                                                                  | every crate in `Cargo.nix`                                            |
| `localCrates`                                                                                                                                                                                                                                                                                                | workspace members and path dependencies                               |
| `dependencyCrates`                                                                                                                                                                                                                                                                                           | every crate that isn't local: registries and git                      |
| `crates`                                                                                                                                                                                                                                                                                                     | `crates.<name>` and `crates."<name>@<version>"`                       |
| `warnings`                                                                                                                                                                                                                                                                                                   | extra warnings, printed when the config is used                       |
| `baseConfig`                                                                                                                                                                                                                                                                                                 | pre-configured defaults, see [Base configs](#base-configs-baseconfig) |
| `rootFeatures`, `featureUnification`, `resolverVersion`, `cargoProfile`, `cargoProfiles`, `applyCargoProfiles`, `cargoProfileDefaults`, `targetFeatures`, `extraTargetFlags`, `dotCargoConfig`, `localCratesSrc`, `localCratesFileset`, `skipNestedCrates`, `buildRustCrateForPkgs`, `defaultCrateOverrides` | see [Settings of the whole build](#settings-of-the-whole-build)       |

For inspection, `Cargo.nix` (and JSON mode) also has
`crate2nixConfigCrates."<name>@<version>".<variant>`, the merged settings of
each crate, and `crate2nixConfigLayers.<layer>` (e.g.
`crate2nixConfigLayers.crates."ring@0.17"`), each layer's settings as
written, before merging.

The options carry descriptions, so `nixosOptionsDoc` can render this table
from the module, e.g. for crate2nix's docs.

## Semantics

### Evaluation

* The modules are evaluated with `lib.evalModules` **once per `Cargo.nix`
  call** and package set: once for the target's `pkgs`, and once more for
  `pkgs.buildPackages` only when cross-compiling (the `pkgs` module
  argument differs). Never per crate.
* The layers (`allCrates`, `localCrates`, `dependencyCrates`, `crates.<key>`) are kept
  unmerged, as modules (`types.deferredModule`), with the priorities and
  files of their definitions. Each layer is evaluated once on its own,
  which also validates it.
* The generated per-crate data (dependencies, features, targets) stays out
  of the module system. crate2nix groups the `crates` keys by name once
  and, per crate and variant (normal, build platform, test graph, both),
  merges the definitions of the layers that apply with the module system's
  own `lib.modules.mergeDefinitions`, on first use. Crates without a
  `crates.<key>` of their own share the merged defaults of `allCrates` and
  `localCrates` or `dependencyCrates`, at most 8 merges; only crates with
  keys get merges of their own.
* Without a `crate2nixConfig` argument and without a `crate2nix-config.nix`,
  nothing is evaluated and every derivation stays as it is. (With
  `manifestsOnly`, `appliedCargoNix` and the `default.nix` of
  `generatedCargoNix` always pass a module, for `localCratesSrc`.)
* A config that sets nothing for a crate leaves that crate's derivation as
  it is: crate2nix only adds attributes that a layer sets.
* With modules, the settings of the whole build are read from the evaluated
  config (for the target's package set), before anything else: they decide
  the features and profiles that the graphs are built with. Without
  modules, the arguments and the defaults are used directly.

### Merging

For one crate, the settings of these layers are merged, if they apply to it:

1. `allCrates`
2. `localCrates` if the crate is local, `dependencyCrates` otherwise
3. `crates.<name>`
4. `crates."<name>@<partial version>"`, shorter versions first
   (`ring@0`, `ring@0.17`, `ring@0.17.8`)

plus, after each layer, its `buildPlatform` block for a crate built to run
during the build and its `test.build` block in the test graph. `test.build`
applies to a crate in both roles; it has no `buildPlatform` block of its
own.

Planned: a layer's
[`targetPlatform`](#settings-for-the-crates-of-the-target) block in the place of
its `buildPlatform` block, for all other crates. A crate gets one of the two
blocks, so they never conflict with each other. `test.build` gets no
`targetPlatform` block either, so settings only for the target's test builds
(e.g. `-C instrument-coverage`) stay impossible.

They merge like the definitions of a NixOS option, there is no implicit
"most specific wins":

* **Lists** (flags, inputs, patches) concatenate in the order above, so the
  flags of more specific layers come later and win where `rustc` lets the
  last flag win. `lib.mkBefore`/`lib.mkAfter` order the definitions within a
  layer.
* **Single values** (`capLints`, `src`, `lints`, a variable of `env`):
  equal values agree; different values are a **conflict** unless a priority
  decides. Make the general setting a default, or force the specific one:

  ```nix
  { lib, ... }:
  {
    allCrates.capLints = lib.mkDefault "allow";
    crates.my_macros.capLints = "warn"; # wins over the default
  }
  ```

  Without `lib.mkDefault`, evaluation stops with the module system's error,
  which names the crate, the role and where both values come from:

  ```text
  error: The option `crates."my_macros@0.1.0".buildPlatform.capLints' has conflicting definition values:
  - In `/…/crate2nix-config.nix, via option allCrates.buildPlatform': "allow"
  - In `/…/crate2nix-config.nix, via option crates.my_macros': "warn"
  Use `lib.mkForce value` or `lib.mkDefault value` to change the priority on any of these definitions.
  ```

* **Hooks** (`preBuild`, …) concatenate; `dropDependencies` is a bool;
  `overrideBuildRustCrateArgs` functions concatenate and run after all other
  settings.
* **Base configs** define their settings with priority 1200, so any
  definition beats them; see [Base configs](#base-configs-baseconfig).

crate2nix merges every combination up front (the shared defaults and each
crate with keys, in all four variants) when the config is first used, so
that conflicts show up before anything is built, also in a role that a
crate isn't built in.

`defaultCrateOverrides` (nixpkgs' crate overrides, or yours) apply after
them, inside `buildRustCrate`, as today. `buildInputs`,
`nativeBuildInputs`, `extraRustcOpts` and `extraRustcOptsForBuildRs` are
arguments of `buildRustCrate`, too: the config passes them as arguments,
which crate overrides don't change. So a crate override that sets one of
these lists, e.g. `buildInputs = [ openssl ];` in nixpkgs' override of
`openssl-sys`, keeps what the config adds, and the config's flags come
after those of the crate overrides. The other lists (`extraLinkFlags`,
`propagatedBuildInputs`, `patches`) and the hooks are attributes of the
crate: a crate override that sets one replaces what the config added, and
one that sets an attribute replaces a variable of `env` with the same
name; add to such crates in a crate override of your own.
`overrideBuildRustCrateArgs` functions don't see the four lists passed as
arguments. (With a `buildRustCrate` without `override`, they are
attributes, as the others.) A proc macro keeps `extraRustcOpts` as an attribute,
so that an `extraRustcOptsForProcMacro` of the crate still replaces it.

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
paths), only their evaluation is repeated. The planned
[`targetPlatform`](#settings-for-the-crates-of-the-target) settings split them
off in the same way.

Cargo's profiles decide between a package setting and `build-override`
by a fixed order (`[profile.*.package.<name>]` wins). Here, a setting for
the crate and one for the role that disagree are a conflict that the user
decides with a priority, see [Merging](#merging).

## Validation and warnings

Errors stop the evaluation with all problems at once:

* **Names that aren't options** in a layer: crate2nix's own error (layers
  accept any name and crate2nix checks them), which names the layer and the
  files that define it, and suggests only options that exist; see the
  example below. Elsewhere (e.g. a typo at the top level), the module
  system's error.
* **Conflicting values** of a crate's settings, see [Merging](#merging).
* **Keys that name no crate**: checked against all crates in `Cargo.nix`,
  not only those in the evaluated graph, so a key for a crate of another
  member isn't an error; with suggestions:

  ```text
  error: crate2nix: invalid crate2nixConfig:
    * `crates."dep@9"`: no version of `dep` in Cargo.nix matches `9`, it has 1.2.3.
    * `crates."depp"`: there is no crate `depp` in Cargo.nix. Did you mean `dep`?
  ```

* **Settings that aren't options**, each with a hint:

  | Setting                                                                           | Instead                                                                  |
  | :-------------------------------------------------------------------------------- | :----------------------------------------------------------------------- |
  | `features`, `dependencies`, `buildDependencies`                                   | `rootFeatures`, `Cargo.toml`; `dropDependencies` for a workspace-hack    |
  | `crateName`, `version`, `edition`, `crateBin`, `procMacro`, `type`                | they come from `Cargo.toml`; `crates."<name>@<version>"` for one version |
  | `release`, `codegenUnits`, `-C opt-level`, `-C codegen-units` in `extraRustcOpts` | [cargo profiles](/crate2nix/30_building/60_profiles/)                    |
  | `buildTests`, `useClippy`                                                         | `checks`                                                                 |

  All of them are reported together:

  ```text
  error: crate2nix: invalid crate2nixConfig:
    * `allCrates.buildPlatform.useClippy` (in `/…/crate2nix-config.nix`) is not an option:
      clippy isn't a setting of the build. crate2nix plans to run it as a check, see …
    * `dependencyCrates.noSuchThing` (in `/…/crate2nix-config.nix`) is not an option.
    * `crates."my_macros".extraRustcOpt` (in `/…/crate2nix-config.nix`) is not an option.
      Did you mean `crates."my_macros".extraRustcOpts`?
    * `crates."my_macros".features` (in `/…/crate2nix-config.nix`) is not an option:
      crate2nix resolves the features of all crates before building them. Set the features of
      the workspace members with the `rootFeatures` argument, and those of dependencies in
      Cargo.toml.
  ```

  (Wrapped here; each problem is one line.)

  An earlier version declared these as hidden options that throw; the
  module system's "Did you mean" then suggested them, e.g. `edition` for a
  typo.

* **Escape hatch**: `overrideBuildRustCrateArgs = attrs: { … }` changes any
  `buildRustCrate` argument, unchecked, as a crate override would. Its name
  says what it is.

**Warnings** point at settings that work but probably aren't meant:

* `-C target-cpu` or `-C target-feature` in `allCrates.extraRustcOpts` when
  cross-compiling: they reach the crates built for the build platform, too.
  The planned [`targetPlatform`](#settings-for-the-crates-of-the-target) is the
  place for them, and the warning will say so.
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

| Unreleased                                        | Proposal                                                                                               |
| :------------------------------------------------ | :----------------------------------------------------------------------------------------------------- |
| `runTests` as a list, `"doc"`                     | keep as `.override` sugar for the same kinds, or drop in favour of `checks`/`test.run.<kind>.enable`   |
| `testBuildOnly` attribute                         | keep: the test build itself (`checks.tests` runs it)                                                   |
| `.override { cargoProfile }`                      | the `cargoProfile` option, later `variants`                                                            |
| `crateConfig` argument, `crate-config.nix` (#550) | removed, see below                                                                                     |
| JSON mode's `crateConfig` (#560)                  | removed, see below                                                                                     |

### JSON mode

`lib/build-from-json.nix` takes `crate2nixConfig` and
`crate2nixConfigFile ? src + "/crate2nix-config.nix"` and evaluates them
with the same library, as similarly as feasible:

* The same layers, merging, validation, `baseConfig` and inspection
  (`crate2nixConfig`, `crate2nixConfigCrates`, `crate2nixConfigLayers`).
* `dotCargoConfig` applies, and its arguments `buildRustCrateForPkgs` and
  `defaultCrateOverrides` are options, too. The other settings of the
  whole build (features, profiles) don't apply, as cargo resolved the features when generating the
  JSON and JSON mode has no profiles: setting them warns.
* **Base configs have JSON variants**: in JSON mode, a base config leaves
  out what JSON mode can't apply. `"0.16"` sets `dotCargoConfig`,
  `localCrates.capLints`, `localCrates.lints` and the tests check, but
  neither the profile settings nor `featureUnification`, since cargo
  resolves the features of the JSON for the whole workspace anyway. (An internal option,
  `format = "json"`, tells the base configs where they are used; the
  settings are wrapped in `lib.mkIf`, so that the names don't depend on the
  config.)
* `buildPlatform` applies to the crates of its build-platform graph, which
  JSON mode already builds separately, and the planned `targetPlatform` to all
  other crates.
* `test.build` applies only to the tested workspace member: JSON mode takes
  every dependency of a test build from its one shared graph (in `Cargo.nix`,
  it applies to every crate of the test graph).
* The options that don't apply read as `Cargo.nix`'s defaults, so that
  modules shared with `Cargo.nix` can read them.

### `crateConfig` and `crate-config.nix`

`crateConfig` existed as an ignored argument since 0.10.0; #550 gave it
meaning, unreleased. It is removed again before 0.16, as everything it did
is a setting of `crate2nixConfig`. A `crate-config.nix` isn't read any
more. The equivalents:

| `crateConfig`                                               | `crate2nixConfig`                                                                  |
| :---------------------------------------------------------- | :--------------------------------------------------------------------------------- |
| `{ extraRustcOpts = [ … ]; }` (also the other lists)        | `allCrates.extraRustcOpts = [ … ];`                                                |
| `attrs: lib.optionalAttrs (attrs.crateName == "foo") { … }` | `crates.foo = { … };`                                                              |
| settings for your own crates only                           | `localCrates = { … };`                                                             |
| `codegenUnits = 16;`                                        | `cargoProfiles.<profile>.codegen-units = 16;`, in each profile used                |
| a workspace-hack stub (`dependencies = [ ];` …)             | `crates.workspace-hack.dropDependencies = true;`                                   |
| any other `buildRustCrate` argument                         | `allCrates.overrideBuildRustCrateArgs = attrs: { … };`                             |
| `crate-config.nix` next to `Cargo.nix`                      | `crate2nix-config.nix` with a module, e.g. `{ pkgs, ... }: { allCrates = { … }; }` |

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

| Before                                                                                                                          | After                                                              |
| :------------------------------------------------------------------------------------------------------------------------------ | :----------------------------------------------------------------- |
| `defaultCrateOverrides = pkgs.defaultCrateOverrides // { foo = attrs: { buildInputs = [ pkgs.openssl ]; }; }`                   | `crates.foo.buildInputs = [ pkgs.openssl ];`                       |
| `foo = attrs: { extraRustcOpts = attrs.extraRustcOpts ++ [ "x" ]; }`                                                            | `crates.foo.extraRustcOpts = [ "x" ];`                             |
| `crateConfig = { extraRustcOpts = [ "x" ]; }`                                                                                   | `allCrates.extraRustcOpts = [ "x" ];`                              |
| `crateConfig = crate: lib.optionalAttrs (crate.crateName == "workspace-hack") { dependencies = [ ]; buildDependencies = [ ]; }` | `crates.workspace-hack.dropDependencies = true;`                   |
| `build.override { runTests = true; testInputs = [ pkgs.jq ]; }`                                                                 | `crates.<m>.test.run."*".inputs = [ pkgs.jq ];` and `checks.tests` |
| second `Cargo.nix` import with test overrides                                                                                   | `crates.<m>.test.build.src = …;`                                   |
| `useClippy = true` in a crate override (ignored)                                                                                | `crates.<m>.checks.clippy.enable = true;`                          |
| `build.override { features = [ "sqlite" ]; }`                                                                                   | `rootFeatures = [ "sqlite" ];`                                     |
| `build.override { cargoProfile = "dev"; }`                                                                                      | `cargoProfile = "dev";`                                            |

The sample projects whose tests use overrides keep those tests, for
compatibility, and get a twin with the recommended syntax (named
`*_crate2nix_config` in `tests.nix`) as soon as crate2nixConfig supports
it, e.g. `bin_with_git_submodule_dep`. Those for `runTests`, `testInputs`
or `testCrateFlags` come with `test.run` and `checks`. The tests of the
settings that are only options, and of `crateConfig`, which is removed, use
`crate2nixConfig` alone.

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

**"Most specific wins" instead of conflicts.** The first prototype merged
the layers in plain Nix: lists appended, and for single values the most
specific layer won, with a fixed order between crate keys and the
`buildPlatform` role (where cargo's profiles and this proposal disagreed).
It needs no priorities for the common "set it everywhere, change it for one
crate" case, but every single value has an implicit order that users must
know, and a setting can silently lose. Merging with the module system costs
about the same ([Measurements](#measurements)), reports every disagreement
with both locations, and uses the priorities NixOS users know. The price
is a `lib.mkDefault` on general settings that crates override.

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

**No `targetPlatform`, only `lib.mkForce [ ]` in `buildPlatform`.** Works
[today](#without-targetplatform), but every setting is written twice, and the
reset also drops settings meant for both roles.

**An `isHost` argument for `buildRustCrateForPkgs`**
([#481](https://github.com/nix-community/crate2nix/pull/481), for JSON mode).
The settings would have to be written as a wrapper of `buildRustCrate`, which
can't be merged, validated or set per layer.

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

| Workspace               | Evaluated                              |               master |         prototype, no config |             + neutral config |                + full config |
| :---------------------- | :------------------------------------- | -------------------: | ---------------------------: | ---------------------------: | ---------------------------: |
| 60 members, 103 crates  | the config alone (validation, merging) |                    – |                    13k calls |                   128k calls |                   279k calls |
| 60 members, 103 crates  | `workspaceMembers.member_0.build`      |  0.54 s, 0.19M calls |  0.63 s, 0.19M calls (+0.0%) |   0.66 s, 0.32M calls (+66%) |  0.70 s, 0.47M calls (+146%) |
| 60 members, 103 crates  | `allWorkspaceMembers`                  |  0.68 s, 0.52M calls |  0.94 s, 0.52M calls (+0.1%) |   0.83 s, 0.64M calls (+25%) |   0.98 s, 0.80M calls (+55%) |
| 60 members, 103 crates  | every `workspaceMembers.<m>.build`     |  2.98 s, 2.02M calls |  3.61 s, 2.03M calls (+0.4%) |  3.42 s, 2.16M calls (+7.2%) |   4.16 s, 2.36M calls (+17%) |
| 150 members, 303 crates | the config alone (validation, merging) |                    – |                    17k calls |                   132k calls |                   282k calls |
| 150 members, 303 crates | `workspaceMembers.member_0.build`      |  0.74 s, 0.27M calls |  0.88 s, 0.27M calls (+0.1%) |   0.88 s, 0.40M calls (+48%) |  1.10 s, 0.55M calls (+105%) |
| 150 members, 303 crates | `allWorkspaceMembers`                  |  2.42 s, 3.12M calls |  2.66 s, 3.12M calls (+0.0%) |  3.10 s, 3.25M calls (+4.2%) |  2.83 s, 3.41M calls (+9.2%) |
| 150 members, 303 crates | every `workspaceMembers.<m>.build`     | 55.05 s, 21.5M calls | 62.78 s, 21.6M calls (+0.3%) | 66.72 s, 21.8M calls (+1.4%) | 58.39 s, 22.3M calls (+3.6%) |

Percentages are function calls relative to master. CPU times vary by 10–20%
between runs on the machine used (e.g. 0.10 to 0.13 s for importing nixpkgs
alone, and the "no config" column does exactly the work of master), so
differences of that size are noise; the function call counts are exact.
The numbers are for the prototype with per-crate merging as described
above.

* **Without a config, nothing changes**: +0.0 to +0.4% function calls (one
  check per crate whether there is a config). "The config alone" without
  modules is only evaluated when `cargoNix.crate2nixConfig` is inspected.
* **The config costs about the same for both workspaces**: 128k to 282k
  function calls, a few hundredths of a second, for 20 to 42 crate entries
  with test-target submodules. That covers evaluating the modules, each
  layer on its own, and merging every crate with keys of its own in all four
  variants (validation merges all of them up front). It depends on the
  number of crate entries, not on the size of the workspace, and shows as a
  large percentage for a single small member and as 1–4% for whole large
  workspaces.
* **Per crate, the cost is a lookup**: the merged settings are computed once
  per crate (or shared default) and variant, and split once into what is
  appended, concatenated or replaced. A first version that combined the
  layers on every use cost 1.2M extra calls (+60%) for "every member" of
  the small workspace; memoizing brought that to +7%. Applying settings
  that weren't pre-split cost another 1.6M calls (+7%) for "every member" of
  the large workspace with the full config.
* **Merging with the module system costs about the same as the first
  prototype's "most specific wins"**: from −1% to +7% of its function calls
  for the evaluated members (+7% for one member of the small workspace with
  the full config, −1% for all members of the large one). The config alone is
  cheaper for test-only settings (128k instead of 200k calls), as only the
  build settings of each layer are read, and dearer for build settings
  (279k instead of 242k), because of the merges.
* **"Full" includes what the config asks for**: e.g. evaluating
  `pkg-config` for 20 crates' `nativeBuildInputs`, and derivations that
  differ from master's. It isn't overhead of the module system.
* **Arguments as options** add under 1,000 function calls per `Cargo.nix`
  call with a config and change nothing without one.
* **The current prototype is cheaper than the table**: with
  `dependencyCrates`, and layers that check unknown names themselves
  instead of declaring hidden options for the rejected ones, the 60-member
  workspace needs, in function calls (relative to master): the config alone
  89k (neutral) and 199k (full); `member_0` 0.28M (+46%) and 0.39M
  (+105%); `allWorkspaceMembers` 0.61M (+18%) and 0.72M (+39%); every
  member 2.13M (+5.3%) and 2.28M (+13%). Without a config, nothing
  changed.

To reproduce: generate `Cargo.nix` for
`pkgs.callPackage ./sample_projects/many_members { }`, then
`NIX_SHOW_STATS=1 nix-instantiate --eval --strict -E '…allWorkspaceMembers.drvPath'`.

## Implementation status

Implemented (the checks and `test.run` are experimental):

* The `Cargo.nix` arguments `crate2nixConfig` (a module or a list) and
  `crate2nixConfigFile ? ./crate2nix-config.nix` (`null` disables it; a
  missing default file is ignored, a missing passed one is an error); the
  file's module and the argument merge. `generatedCargoNix` with
  `manifestsOnly` keeps `crate2nix-config.nix`, and `appliedCargoNix` passes
  `crate2nixConfig` on.
* The layers `allCrates`, `localCrates`, `dependencyCrates` and
  `crates.<key>` (with cargo's partial versions), their `buildPlatform` and
  `test.build` blocks, merged per crate as [described](#merging), with
  shared defaults for crates without keys of their own.
* The settings `extraRustcOpts`, `extraRustcOptsForBuildRs`,
  `extraLinkFlags`, `buildInputs`, `nativeBuildInputs`,
  `propagatedBuildInputs`, `patches`, `env`, `capLints`, `src`, the hooks,
  `dropDependencies` and `overrideBuildRustCrateArgs`, applied before the
  crate overrides. `buildInputs`,
  `nativeBuildInputs`, `extraRustcOpts` and `extraRustcOptsForBuildRs` as
  arguments of `buildRustCrate`, which crate overrides don't replace.
* Validation: crate keys, names that aren't options (with hints and
  suggestions), profile flags in `extraRustcOpts`, conflicts; the
  cross-compilation warning.
* Inspection: `cargoNix.crate2nixConfig`, `crate2nixConfigCrates` and
  `crate2nixConfigLayers`.
* The [settings of the whole build](#settings-of-the-whole-build) as options
  (`rootFeatures`, `cargoProfile`, `dotCargoConfig`, …): those that are
  still arguments of `Cargo.nix` (the ones from 0.15) beat the modules if
  passed, also `lib.mkForce`, and the modules beat the defaults. The others
  are no arguments of `Cargo.nix` any more.
* [JSON mode](#json-mode): `lib/build-from-json.nix` takes
  `crate2nixConfig` and `crate2nixConfigFile`, with the same layers,
  merging, validation and inspection; `buildRustCrateForPkgs`,
  `defaultCrateOverrides` and `dotCargoConfig` are options there, the other
  argument options warn.
* The `baseConfig` option with `"0.16"`, also in JSON mode (its JSON variants).
* The library is `crate2nix/templates/nix/crate2nix/config.nix`, embedded
  into `Cargo.nix` as `internal.crate2nixConfigLib`, and imported by
  `lib/build-from-json.nix`.
* Generating without the embedded library, with the
  [library shipped with crate2nix](#shipped-with-crate2nix-or-embedded):
  `crate2nix generate --no-embed-lib` (or `"embedLib": false` in
  `crate2nix-generate.json`, or `embedLib = false` of `generatedCargoNix`), the
  `crate2nixLib` argument with the generator's library as its default
  (crate2nix built with Nix, while the path is in the store), and
  `--no-crate2nix-lib-default` (or `"crate2nixLibDefault": false`);
  `crate2nix.lib.cargoNixLib` of the flake and `cargoNixLib` of
  `tools.nix`. The generated file checks the library's
  `interfaceVersion`.

* The [flake-parts module](#with-flake-parts) `crate2nix.flakeModules.default`:
  `perSystem.crate2nix.{cargoNix, config, args}`, the result as
  `cargoNixResult`, and `packages.enable` (off by default).

* `crateConfig` and `crate-config.nix` (unreleased) are removed, and so are
  the arguments of `Cargo.nix` added after 0.15 that are options.

* `lints`: a table, or `"cargo"` for the `[lints]` of `Cargo.toml`, which
  the generator reads for local crates (resolving `lints.workspace = true`)
  and writes into `Cargo.nix` and the JSON output; `localCrates.lints =
  "cargo"` in `"0.16"`.

* [Checks](#checks-in-a-flake): `checks.<name>.enable` in every layer
  (merged per crate like the settings), the `tests` check (all test
  executables of a member with the default runner, in one derivation, in
  its `checkPhase` with `runHook preCheck` and `runHook postCheck`),
  `workspaceMembers.<m>.checks.<check>` and `rootCrate.checks`, the flat
  `cargoNix.checks` (`"<member>-<check>"`), `crate2nix.checks.enable` of the
  flake-parts module, and `localCrates.checks.tests.enable = true` in
  `"0.16"`. Not yet: checks in JSON mode (which has no `runTests` either),
  `checks.testTargets` and runners.
* The `doctests` check: the documentation tests of a member's library, in the
  same way, with crate2nix's `buildRustCrate` (evaluating it with another
  one is an error that says how to switch); with `tests`, both share one
  test build. Not in `"0.16"`, whose default `buildRustCrate` is still
  nixpkgs'.
* The `clippy` check: the member checked once more with `clippy-driver`
  (lib and binaries, like `cargo clippy`) in the graph of `build`, with its
  lints uncapped and `checks.clippy.args` (default `[ "-Dwarnings" ]`);
  with crate2nix's `buildRustCrate` (its new `"clippy"` feature). Like
  `cargo clippy`, it only checks the member's targets, without code
  generation (`buildRustCrate`'s `checkOnly`); the dependencies are those of
  `build`. Its output has only the metadata (`.rmeta`) of the targets, so
  the check leaves out the hooks after compilation (`postBuild`,
  `preInstall`, `postInstall`, `preFixup`, `postFixup`), which might use the
  libraries or executables; `preConfigure`, `postConfigure` and `preBuild`
  stay. A
  lint fails the check, never `build`. The `args` come after the crate's lints,
  and the profile is that of `build`. With another Rust toolchain, override
  `buildRustCrate`'s `clippy` together with `rustc`. Not in `"0.16"`.
  `rustcWrapper` stays internal, and clippy has no `targets` option yet.
* `checks.clippy.tests = true` (default `false`), with `clippy.enable`: the
  `clippyTests` check (`"<member>-clippyTests"` in `cargoNix.checks`), like
  `cargo clippy --tests`. It compiles the unit tests of the library and of
  the binaries and the integration tests with `clippy-driver`, as the test
  build of the `tests` check compiles them: in the test graph, with the
  dev-dependencies, the test profile and `test.build`, with both kinds of
  `featureUnification`. Like `clippy`, it only checks the member's
  targets, without code generation (`checkOnly`), so it doesn't link or
  produce test executables; its output has only their metadata
  (`.rmeta`), and it leaves out the same hooks. The dependencies and
  dev-dependencies are built as usual. Lints only in test code (`#[cfg(test)]`,
  `tests/`) fail it, not `clippy`; with `clippy`, it covers the targets
  of `cargo clippy --all-targets` except for examples and benchmarks. It
  is a check of its own rather than part of `clippy`, so that both build in
  parallel, a failure names the targets that have the lint, and `clippy`
  stays the same derivation. Its derivation is named
  `rust_<crate>-<version>-test-clippy` (`clippy`'s is
  `rust_<crate>-<version>-clippy`), which is what build logs show. Needs
  crate2nix's `buildRustCrate`, as `clippy` (with one without `checkOnly`,
  it compiles the test executables as the `tests` check does).
* `test.run`: `enable`, `inputs`, `env`, `flags`, `preRun` and `postRun`
  at `test.run."*"`, `test.run.<kind>."*"` and `test.run.<kind>.<target>`,
  in every layer, for the `tests` and `doctests` checks. Not yet: runners, and
  the warning for settings of targets that `tests.json` doesn't list.
* `crate2nix generate` writes the integration tests of workspace members
  (`testTargets`, from `cargo metadata`: `name`, `path`,
  `requiredFeatures`; without those with `test = false`, which `cargo test`
  doesn't run) into `Cargo.nix` and the JSON output, so that they are known
  without building, e.g. for per-target checks. A target whose path is
  outside the package is left out with a warning.
* `workspaceMembers.<m>.runTests { kinds; targets; inputs; env; flags;
  preRun; postRun; name; }` (and `rootCrate.runTests`): a derivation that
  runs selected tests of `testBuildOnly` with the default runner, with the
  `test.run` settings and then these; the selected targets run whatever
  `test.run` enables. The `tests` check runs the same `testBuildOnly` (with the
  `doctest` output when the `doctests` check is enabled). See [Running
  selected tests](/crate2nix/30_building/40_tests/#running-selected-tests-runtests).

Planned: [`targetPlatform`](#settings-for-the-crates-of-the-target) in every
layer. In a prototype, the logic needed changes only in `config.nix`: the option,
its block in the merging and the validation, and splitting the roles when it is
set. With `Cargo.nix`, it gives the same derivations as the `lib.mkForce`
workaround. The prototype doesn't change the cross-compilation warning yet.

Planned as a change of its own, as it affects existing builds: the
`buildPlatform` role for [proc-macro workspace
members](#proc-macro-workspace-members). It takes:

* Building such a root crate in the graph for the build platform, in `default.nix`,
  `cargo-nix.nix` and JSON mode. Its features are resolved for both platforms:
  with `featureUnification = "workspace"`, they also count for the crates of the
  target, as with cargo.
* Running its tests when cross-compiling: with the build platform's package set,
  also for the runner and the `inputs` of `test.run`.
* The warning about binaries when cross-compiling.
* A fix in `buildRustCrate`, so that integration tests and binaries find the
  proc-macro of their own package: it looks for an `.rlib`.

If `targetPlatform` comes first, it also applies to proc-macro members that are
built directly, until this change.

Next: the open questions (a kind level in `checks`, `rustcWrapper`,
nextest), then 0.16.

## Decided

* No new defaults without a base config: without `baseConfig`, builds stay
  as with crate2nix 0.15, and no checks exist unless enabled.
* `test.build` has no `buildPlatform` block of its own.
* A passed argument beats the modules, also `lib.mkForce`.
* Lists from several modules concatenate; `lib.mkForce` (or any higher
  priority) replaces them.
* A layer for every crate that isn't local: `dependencyCrates`.
* A per-layer view (`crate2nixConfigLayers`), and an error for a passed
  `crate2nixConfigFile` that doesn't exist.
* The library is embedded by default; `"embedLib": false` (or
  `--no-embed-lib`) leaves all of it out of `Cargo.nix`, and crate2nix
  ships it. Whether it is embedded and which base config a project uses
  are separate choices: the base config is chosen in a `crate2nixConfig`
  module only.
* JSON mode as similar as feasible, with JSON variants of the base configs;
  a flake-parts option `perSystem.crate2nix.config`.
* Lists concatenate in layer order across layers: the order per crate is
  clear.
* `crate2nixLib` defaults to the library of the crate2nix that generated
  the file, where that is possible (a crate2nix built with Nix, impure
  evaluation).
* The flake-parts module can fill `packages`, off by default; filling
  `checks` comes with the checks of `Cargo.nix`, without an interim API.
* `--no-crate2nix-lib-default` (or `"crate2nixLibDefault": false`) leaves
  the store path out, for files kept in a repository.
* `crateConfig` and `crate-config.nix` are removed before 0.16: they were
  never released with an effect. The settings of the whole build that 0.15
  didn't have are options only, not arguments of `Cargo.nix`.
* `lints = "cargo"` uses the `[lints]` that the generator writes into
  `Cargo.nix`; off by default, on for local crates in `"0.16"`.
* The `tests`, `doctests` and `clippy` checks are part of 0.16; `fmt` follows.
* Proc-macros always have the `buildPlatform` role, as with cargo, also if they
  are built directly ([planned](#proc-macro-workspace-members)).
* The counterpart of `buildPlatform` is named `targetPlatform` (planned), see
  [the reasons](#settings-for-the-crates-of-the-target).

## Open questions

The decisions above settle the questions raised while prototyping. What
remains open is the part that isn't prototyped yet and is planned before
the release: `test.run` and runners, and the checks of JSON mode.
