---
title: "crate2nixConfig: crates, tests and checks as a module"
---

`crate2nixConfig` is one place to configure how the crates of a `Cargo.nix`
are compiled, how their tests run and which checks exist, as a module of the
nixpkgs module system:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    # For the `clippy` check, see "Checks in a flake".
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
[Merging](#merging). The argument takes a module or a list of modules. To use
another file, pass `crate2nixConfigFile`; `null` ignores
`crate2nix-config.nix`. A missing `crate2nix-config.nix` is fine, a missing
file that you pass is an error.

The merged settings of each crate can be inspected:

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
    # Doctests for every library of the workspace (with crate2nix's
    # `buildRustCrate`, see "Checks in a flake").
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

| `baseConfig`     | Settings                                                                                                                                                                                                                                                                                                                                                                                       |
| :--------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `null` (default) | none of the settings below                                                                                                                                                                                                                                                                                                                                                                     |
| `"0.16"`         | `applyCargoProfiles = true`, `cargoProfileDefaults = true` and `dotCargoConfig = true` (build like cargo); `featureUnification = "workspace"`; `localCrates.capLints = "warn"`; `localCrates.lints = "cargo"`; `localCrates.checks.tests.enable = true`; `buildRustCrateForPkgs` = [crate2nix's `buildRustCrate`](/crate2nix/30_building/50_build_rust_crate/) (only without embedded library) |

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
  isn't ready when 0.16 is released goes into a later base config. This is about the
  choice of crate2nix's `buildRustCrate`, not its content: it comes with the crate2nix
  version you use, so fixes to it can change derivations.
* **crate2nix's `buildRustCrate`** needs nixpkgs 26.11, and ignores overlays that
  change `pkgs.buildRustCrate`. If you have one, or an older nixpkgs, set
  `buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;`.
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
  it uses [crate2nix's `buildRustCrate`](/crate2nix/30_building/50_build_rust_crate/),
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
  module](#with-flake-parts) pass it automatically.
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

A layer can also be a module with arguments, inline or in a file of its own:

```nix
{
  localCrates = { pkgs, ... }: { buildInputs = [ pkgs.openssl ]; };
  crates.openssl-sys = ./openssl-sys.nix;
}
```

Layers get `pkgs`, `lib`, and `config` and `options` (those of the layer).
Other module arguments only reach the surrounding module.

### Settings for the crates that run during the build

Build scripts, proc-macros and their dependencies run on the build platform
while the other crates are compiled. `buildPlatform` gives them settings of
their own:

```nix
{
  # No debug info for the crates that run during the build, here a
  # proc-macro, also in a debug build of the workspace.
  crates.serde_derive.buildPlatform.extraRustcOpts = [ "-C" "debuginfo=0" ];

  # CPU-specific flags for your own crates (also for your proc-macros;
  # `targetPlatform` below leaves those out).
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

`targetPlatform` is the counterpart of `buildPlatform`: its settings apply to
all crates except those that run during the build. Every crate is compiled for
exactly one of the two roles at a time, also when you don't cross-compile.
A proc-macro never counts as a crate of the target, also not [as a workspace
member](#proc-macro-workspace-members) that you build directly.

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

The [Kani sample project](https://github.com/nix-community/crate2nix/tree/master/sample_projects/kani_target_platform)
contains a complete configuration with a pinned upstream Kani release and its
matching nightly Rust compiler. It verifies a crate2nix-built library with
Kani's standalone driver, including a dependency compiled for both roles.
Run it on x86_64 Linux from a crate2nix checkout:

```sh
nix-build --extra-experimental-features flakes sample_projects/kani_target_platform
```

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
* **Crates in both roles** are compiled twice, as with `buildPlatform`, which
  needs crate2nix's `buildRustCrate`; see [the caveat
  below](#build-platform-crates).

<!-- markdownlint-disable MD033 -->
<details>
<summary>Why the names <code>buildPlatform</code> and <code>targetPlatform</code>?</summary>

The two roles have different names in other tools:

|                 | Runs during the build | What you build             |
| :-------------- | :-------------------- | :------------------------- |
| crate2nixConfig | `buildPlatform`       | `targetPlatform`           |
| cargo           | host                  | target                     |
| nixpkgs         | `buildPlatform`       | `hostPlatform`             |
| Bazel, Buck2    | execution platform    | target platform            |

`buildPlatform` is nixpkgs' term. Cargo's "host" for the same role would be
misleading in Nix code, where the host is the platform that the result runs on.

`targetPlatform` agrees with cargo (`cargo build --target`), Bazel and Buck2.
The drawback: in nixpkgs, `targetPlatform` is the platform that a *compiler*
generates code for, which has no meaning for an ordinary crate.

nixpkgs' `hostPlatform` would be misleading, too: cargo calls the build machine
the host, so cargo users would read it as the opposite role.

Both names stand for a role rather than a machine: without cross-compiling, the
platforms are the same, but each crate still gets only the settings of its role.

</details>
<!-- markdownlint-enable MD033 -->

#### Proc-macro workspace members

A proc-macro always runs during the build, so a crate with a proc-macro library
always has the `buildPlatform` role, with everything it depends on. That also
applies if you build it directly: in `workspaceMembers.<macro>.build`,
`rootCrate.build`, `allWorkspaceMembers`, the test builds and the checks. Cargo
also builds a proc-macro library for the host, even with
`cargo build -p <macro> --target …`.

* The direct build is the same derivation that the crates which use the macro
  get, if the macro and its dependencies have the same features.
* When cross-compiling, proc-macro members are built for the build platform, and
  their tests run there. The `pkgs` of their `test.run.inputs` is the build
  platform's, too.
* With `featureUnification = "workspace"` and resolver "2" or "3", the features
  of the direct build (`rootFeatures`, by default the macro's default features)
  also count where other members use the macro, as with cargo.
* In its test build, the dev-dependencies have the `buildPlatform` role as well.
  If the roles differ, they are compiled once more for these tests. With
  `featureUnification = "workspace"`, the features that they enable also count for
  the build platform's crates in the test builds of other members, as with cargo.

Some differences to cargo remain, the first two because crate2nix builds a whole
package in one derivation, with one set of dependencies:

* **Integration tests**: cargo compiles the unit tests and documentation tests of
  a proc-macro for the host, but the files in `tests/` for the target. Here, all of
  them have the `buildPlatform` role, so `targetPlatform` can't set options for
  them. Settings in `test.build` apply in both roles.
* **Binaries** in the same package as a proc-macro: cargo builds them for the
  target. Here, they have the `buildPlatform` role, too. When cross-compiling,
  crate2nix warns that they are built for the build platform; move them to a
  package of their own.
* **Profiles**: cargo leaves out the profile's `build-override` section for a
  proc-macro that is built directly, but not for its dependencies. crate2nix
  applies it to both, so that the macro isn't compiled twice.
* **Resolver "1"** when cross-compiling: dependencies that a macro only has on the
  build platform (`[target.'cfg(…)'.dependencies]`) are built without features,
  unless another crate enables them, as crate2nix only resolves the features for
  the target. This isn't limited to macros that you build directly.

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

Test settings are in two subtrees, so it is visible what recompiles (see the
[option reference](/crate2nix/90_reference/30_options/#tests)):

* `test.build`: how the crate is compiled in the **test graph**, never for
  `build`;
* `test.run`: how the compiled tests **run**, which never recompiles them.

`test.run."*"` applies to all tests of a crate, `test.run.<kind>."*"` to the
tests of a kind (`lib`, `bins`, `integration`, `doc`) and
`test.run.<kind>.<target>` to one target:

```nix
{ pkgs, lib, ... }:
{
  # The check that runs the tests.
  crates.my_server.checks.tests.enable = true;

  # Fixtures in the test source only: the tests are compiled from it and run
  # in a writable copy of it, and changing a fixture doesn't rebuild `build`.
  # `mkDefault`, as `test.build.src` would conflict with it otherwise. (`src`
  # replaces the crate's default source, without crate2nix's source filter.)
  crates.my_server.src = lib.mkDefault (lib.fileset.toSource {
    root = ./crates/my_server;
    fileset = lib.fileset.difference ./crates/my_server ./crates/my_server/tests/fixtures;
  });
  crates.my_server.test = {
    build.src = lib.fileset.toSource {
      root = ./crates/my_server;
      fileset = ./crates/my_server;
    };

    run."*".env.RUST_LOG = "debug";
    run.lib."*".flags = [ "--skip" "slow" ];

    # The integration test `tests/api.rs`, with a PostgreSQL server in the
    # sandbox. nixpkgs' postgresqlTestHook starts it before the tests, with
    # the database PGDATABASE, sets PGHOST and PGUSER, and stops it after
    # them.
    run.integration.api = {
      inputs = [ pkgs.postgresql pkgs.postgresqlTestHook ];
      env.PGDATABASE = "api_test";
      # Runs when the server is up.
      preRun = "psql -v ON_ERROR_STOP=1 -f tests/fixtures/schema.sql";
      flags = [ "--test-threads=1" ];
    };
  };
}
```

Setup hooks such as `postgresqlTestHook` hook into `preCheck` and
`postCheck`. The checks run the tests in the `checkPhase` with `runHook
preCheck` and `runHook postCheck`, so such hooks work without glue
(`build.override { runTests = true; }` runs them in the `buildPhase`, without
these hooks). As the tests of a check run in one derivation, the `inputs` of any
target are inputs of all of them, and setup hooks apply to all.

The hooks of `preCheck` run once, before all tests, and see the variables of
`env`, so `env` also configures them, e.g. with `PGDATABASE` or
`postgresqlTestUserOptions`:

* They see the variables of every target that the derivation runs, so
  `test.run.integration.api.env`, too. If targets have different values for a
  variable, they see the one of `test.run."*".env`, or none if it isn't set
  there. With [`runTests`](/crate2nix/30_building/40_tests/#running-selected-tests-runtests),
  only the selected targets count.
* Each test still only gets the `env` of its target, not that of other targets:
  without `PGDATABASE` in their own `env`, other tests don't see the one of
  `api`. If several targets use the database, set it for all of them, e.g. in
  `test.run."*".env`. Variables that a hook sets itself, like `PGHOST` above,
  are there for all tests.
* `postCheck` hooks see the same variables as those of `preCheck`. Hooks of
  other phases don't see `env`, and no hook sees a `PATH` in it: theirs has the
  `inputs`.

`preRun` runs after the hooks of `preCheck`, before each test executable, so it
can use what they started, e.g. to create tables. The hooks don't see what it
exports.

nixpkgs supports `postgresqlTestHook` only on Linux. On macOS, evaluating the
check fails; disabling the target isn't enough, as its `inputs` stay. Make both
conditional there, e.g. with `lib.optionals pkgs.stdenv.hostPlatform.isLinux [
… ]` for `inputs` and `enable = pkgs.stdenv.hostPlatform.isLinux`.

#### A runner: a test in a NixOS VM

When the sandbox isn't enough, a **runner** builds the derivation that runs a
test target, e.g. a NixOS VM test with a database server:

```nix
{ pkgs, ... }:
{
  crates.my_server.test.run.integration.e2e.runner =
    { runScript, name, ... }:
    pkgs.testers.runNixOSTest {
      inherit name;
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

* The target then isn't part of the `tests` check. Its runner's derivation is
  the check `workspaceMembers.<member>.checks.testTargets.<kind>.<target>`,
  `"<member>-test-<kind>-<target>"` in `cargoNix.checks`, if the member has the
  `tests` or [`testTargets`](/crate2nix/30_building/50_checks/#one-derivation-per-test-target)
  checks. Like these, it doesn't exist if the build platform can't run the
  tests.
* `runScript` is a program that runs the test as the `tests` check does: in a
  writable copy of the source in a temporary directory, with the target's
  `env`, `flags`, `preRun` and `postRun`, and the `inputs` in its `PATH`, but
  without their setup hooks (`postgresqlTestHook` etc.): set up what the test
  needs in the runner. It prints the test's output and fails if the test
  fails. It is built for the platform of the tests, with the `inputs` of that
  platform.
* A runner for a target that the test build doesn't have, e.g. because of a
  typo, is an error.
* The argument also has `name` (for the derivation), `testName` and `kind` (the
  target, as in `test.run`), `src` (the source the tests run in), `build` (the
  crate's build), `testBinaries` (its test build, as `testBuildOnly`), `pkgs`
  (those of the crate) and `defaultRunner` (the derivation that runs the target
  as the `tests` check does, e.g. to wrap it). Take it as
  `{ runScript, ... }:`, as it may get more attributes.
* A runner is only for a single target of the kinds `lib`, `bins` and
  `integration`, not in `test.run."*"` or `test.run.<kind>."*"`, and not for the
  doctests: that is an error. Only one layer may set it, unless a priority
  (`lib.mkDefault`, `lib.mkForce`) decides.
* `runTests` and `testRunner` don't use runners: they run the target as
  before. [JSON mode](#json-mode) ignores them, with a warning.

The VM test needs Linux with KVM; make the runner conditional on other
platforms, e.g. `runner = lib.mkIf pkgs.stdenv.hostPlatform.isLinux …`.

### Checks in a flake

Checks are separate attributes, never part of the release build:

```nix
{
  outputs = { self, nixpkgs, crate2nix, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      cargoNix = pkgs.callPackage ./Cargo.nix {
        crate2nixConfig = { lib, ... }: {
          # crate2nix's buildRustCrate, for doctests and clippy; not needed
          # with baseConfig "0.16" and a Cargo.nix generated with
          # --no-embed-lib.
          buildRustCrateForPkgs = crate2nix.tools.x86_64-linux.buildRustCrateForPkgs;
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
* `workspaceMembers.<m>.checks.<check>` (and `rootCrate.checks.<check>`) are
  the enabled checks of a member: `tests` (all test targets, in one
  derivation), `doctests`, `clippy` and `clippyTests` (with
  `checks.clippy.tests`). All but `tests` need [crate2nix's
  `buildRustCrate`](/crate2nix/30_building/50_build_rust_crate/), as above. See
  [Checks](/crate2nix/30_building/50_checks/) for what each of them does.
* `cargoNix.checks` is the flat set for flakes: `"<member>-<check>"`.
* `cargoNix.allWorkspaceMembersChecks.checks` are the same derivations as
  `cargoNix.checks`, evaluated together, which is much faster for a
  workspace with many members if all checks are evaluated anyway, e.g. by
  `nix flake check`. With `featureUnification = "workspace"` (as in
  `baseConfig = "0.16"`), `cargoNix.checks` is as fast; see
  [Checking all workspace members](/crate2nix/30_building/10_building_binaries/#checking-all-workspace-members).
* The config decides which checks exist. Without any `checks` setting and
  without a base config, there are none, as in crate2nix 0.15;
  `baseConfig = "0.16"` enables `checks.tests` for the workspace members.

### With flake-parts

crate2nix's flake exports a flake-parts module, `perSystem.crate2nix` (its options are
in the [option reference](/crate2nix/90_reference/30_options/#flake-parts-module)):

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
is the root crate's, or `allWorkspaceMembers` without a `rootCrate` (in a
workspace with several members).
`crate2nix.checks.enable = true` fills the flake's `checks` with
`cargoNix.checks`, the [checks](#checks-in-a-flake) that `config` enables
(e.g. the tests with `baseConfig = "0.16"`), also off by default.
Setting [`crate2nix.upToDateCheck.enable`](/crate2nix/90_reference/30_options/#crate2nixuptodatecheckenable)
to `true` adds the check that [`Cargo.nix` is up to
date](/crate2nix/20_generating/10_generating/#checking-that-cargonix-is-up-to-date).

### Settings of the whole build

Besides the layers and the [toolchain](#rust-toolchain), the config has options for how the whole `Cargo.nix`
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

### Rust toolchain

By default, the crates are built with the `rustc` of `buildRustCrateForPkgs`, i.e.
that of your nixpkgs. [`toolchain`](/crate2nix/90_reference/30_options/#toolchain)
chooses another one. Set it where you have your
flake inputs, e.g. with the [flake-parts module](#with-flake-parts) or in the
`crate2nixConfig` argument:

```nix
crate2nixConfig.toolchain = {
  file = ./rust-toolchain.toml;
  rustOverlay = inputs.rust-overlay;
};
```

* `file`: the `rust-toolchain.toml`. Without, `rustOverlay` and `fenix` give the latest
  stable toolchain.
* `rustOverlay`: the flake of [rust-overlay](https://github.com/oxalica/rust-overlay).
  You don't need its overlay. If your `pkgs` has the overlay, `file` is enough, also in
  `crate2nix-config.nix`.
* `fenix`: the flake of [fenix](https://github.com/nix-community/fenix), instead of
  `rustOverlay`. For a `file`, it needs the hash of the toolchain in `sha256`, and, if you
  cross-compile, the targets in the file. Write a version there rather than `stable`,
  whose hash changes with each release. fenix reads a `file` with [import from
  derivation](/crate2nix/20_generating/20_auto_generating/); rust-overlay doesn't.
* `package`: any other toolchain, as a function of a package set, e.g.
  `p: p.rust-bin.nightly.latest.default`. It wins over the others. crate2nix calls it with
  the right package set [for
  cross-compilation](/crate2nix/35_toolchains/20_using_a_rust_overlay/#cross-compilation).

The toolchain is put into the `buildRustCrate` in use, nixpkgs' or
[crate2nix's](/crate2nix/30_building/50_build_rust_crate/), as `rustc`, `cargo` and
`clippy`. This also replaces those of a `buildRustCrateForPkgs` that is passed as an
argument. nixpkgs itself keeps its own `rustc`. For the clippy checks, the toolchain needs
the `clippy` component.

`generatedCargoNix` and `appliedCargoNix` run `cargo metadata` before this config is
evaluated: pass them your `cargo` as an argument if nixpkgs' is too old.

## Options overview

This overview shows how the settings of several layers combine; the
[option reference](/crate2nix/90_reference/30_options/) has the details of each option.

Every **layer** (`allCrates`, `localCrates`, `dependencyCrates`, `crates.<key>`) has the same
build options, plus `buildPlatform`, `targetPlatform`, `test` and `checks`:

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
| `lints`                                                                 | `null`, `"cargo"` or a `[lints]` table | single value; two tables merge by tool and lint              |
| `src`                                                                   | `null` or a path                       | single value                                                 |
| `overrideBuildRustCrateArgs`                                            | function or list of functions          | all called, in layer order, last                             |
| `dropDependencies`                                                      | bool (only `crates.<key>`)             | single value                                                 |
| `skipNestedCrates`                                                      | `null` or bool (only `crates.<key>`)   | single value; `null`: the option of the whole build          |
| `buildPlatform`                                                         | the build options above                | merged for crates built for the build platform               |
| `targetPlatform`                                                        | the build options above                | merged for all other crates                                  |
| `test.build`                                                            | the build options above                | merged in the test graph                                     |
| `test.run."*"`, `test.run.<kind>."*"`, `test.run.<kind>.<target>`       | run options                            | see below                                                    |
| `test.manifestDirInStore`                                               | bool, default `true`                   | single value                                                 |
| `checks.<name>.enable`                                                  | `null` or bool                         | single value                                                 |
| `checks.clippy.args`                                                    | list of strings                        | replaced by a definition, concatenated                       |
| `checks.clippy.tests`                                                   | bool                                   | single value                                                 |

"Single value": different values in the layers that apply to a crate are a
conflict unless a priority decides, see [Merging](#merging). The options that
only `crates.<key>` has can't be set in `buildPlatform`, `targetPlatform` and
`test.build`.

`lints`: `"cargo"` takes the `[lints]` of the crate's `Cargo.toml` (with
`lints.workspace = true` resolved from the workspace), which `crate2nix
generate` writes into `Cargo.nix` (and the JSON output) for local crates;
only its `rust` and `clippy` lints apply, as cargo passes only these to
`rustc`. A table has the structure of `[lints]`
(`{ rust.unsafe_code = "forbid"; clippy.all = { level = "warn"; priority = -1; }; }`);
tables of several layers merge by tool and lint. `buildRustCrate` turns
the lints into `rustc` flags, which needs a nixpkgs whose `buildRustCrate` knows
`lints`, or crate2nix's; with lints and `capLints = null`, it doesn't
cap them, so `deny` lints fail the build. `"0.16"` caps them at `"warn"`.

`test.manifestDirInStore`: whether the tests of a local crate are compiled
with `CARGO_MANIFEST_DIR` set to the crate's directory in its source in the
store, which still exists when they run (`env!("CARGO_MANIFEST_DIR")`), see
[Fixtures and `CARGO_MANIFEST_DIR`](/crate2nix/30_building/40_tests/#fixtures-and-cargo_manifest_dir).
With `false`, it is the build directory, as in crate2nix 0.15. It changes only
the test build of the crate, and doesn't apply in JSON mode.

Run options: `enable` (`null` or bool), `inputs` (appended), `env` (merged by
name), `flags` (appended), `preRun`/`postRun` (concatenated), `runner` (one
value, only for a single target, see [A
runner](#a-runner-a-test-in-a-nixos-vm)). Across the
layers that apply to a crate, they merge like the settings. For a target,
`test.run."*"`, `test.run.<kind>."*"` and `test.run.<kind>.<target>` combine
from the general to the specific: the most specific `enable` that isn't `null`
and the most specific value of each variable of `env` win, lists and lines
come in that order. With no `enable`, a check runs all tests of its kinds
(`tests`: `lib`, `bins` and `integration`; `doctests`: `doc`); a check never
runs other kinds. `flags` go to the test executables, for `doc` as `rustdoc
--test-args`; `preRun` and `postRun` run around each test executable, in a
subshell with `env`, after the setup hooks of `inputs` in `preCheck`, which see
`env`, too (see [A test that needs a database](#a-test-that-needs-a-database)).
A failing one stops the check, without its `postRun`. The
targets are named as in `tests.json`, the library with `_` for `-`; `doc` has
one, the library. Priorities belong on single options (`test.run."*".flags =
lib.mkDefault [ … ]`): as for submodules in NixOS, a priority on a block
(`test.run = lib.mkDefault { … }`, or on a target) applies to the whole block,
which a definition with a higher priority replaces.

Top level:

| Option                                                                                                                                                                                                                                                                                                       | Content                                                               |
| :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :-------------------------------------------------------------------- |
| `allCrates`                                                                                                                                                                                                                                                                                                  | every crate in `Cargo.nix`                                            |
| `localCrates`                                                                                                                                                                                                                                                                                                | workspace members and path dependencies                               |
| `dependencyCrates`                                                                                                                                                                                                                                                                                           | every crate that isn't local: registries and git                      |
| `crates`                                                                                                                                                                                                                                                                                                     | `crates.<name>` and `crates."<name>@<version>"`                       |
| `warnings`                                                                                                                                                                                                                                                                                                   | extra warnings, printed when the config is used                       |
| `baseConfig`                                                                                                                                                                                                                                                                                                 | pre-configured defaults, see [Base configs](#base-configs-baseconfig) |
| `toolchain`                                                                                                                                                                                                                                                                                                  | the Rust toolchain, see [Rust toolchain](#rust-toolchain)             |
| `rootFeatures`, `featureUnification`, `resolverVersion`, `cargoProfile`, `cargoProfiles`, `applyCargoProfiles`, `cargoProfileDefaults`, `targetFeatures`, `extraTargetFlags`, `dotCargoConfig`, `localCratesSrc`, `localCratesFileset`, `skipNestedCrates`, `buildRustCrateForPkgs`, `defaultCrateOverrides` | see [Settings of the whole build](#settings-of-the-whole-build)       |

For inspection, `Cargo.nix` (and JSON mode) also has
`crate2nixConfigCrates."<name>@<version>".<variant>`, the merged settings of
each crate (the variants are `normal`, `buildPlatform`, `tests` and
`buildPlatformTests`), and `crate2nixConfigLayers.<layer>` (e.g.
`crate2nixConfigLayers.crates."ring@0.17"`), each layer's settings as
written, before merging.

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
during the build or its `targetPlatform` block for any other crate, and its
`test.build` block in the test graph. A crate gets one of the first two blocks,
so they never conflict with each other. `test.build` applies to a crate in both
roles; it has no `buildPlatform` or `targetPlatform` block of its own, so
settings only for the target's test builds aren't possible.

They merge like the definitions of a NixOS option, there is no implicit
"most specific wins":

* **Lists** (flags, inputs, patches) concatenate in the order above, so the
  flags of more specific layers come later and win where `rustc` lets the
  last flag win. `lib.mkBefore`/`lib.mkAfter` order the definitions within a
  layer.
* **Single values** (`capLints`, `src`, a lint, a variable of `env`):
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
  which names the crate (with e.g. `.buildPlatform` for that role) and where both
  values come from:

  ```text
  error: The option `crates."my_macros@0.1.0".capLints' has conflicting definition values:
  - In `/…/crate2nix-config.nix, via option allCrates': "allow"
  - In `/…/crate2nix-config.nix, via option crates.my_macros': "warn"
  Use `lib.mkForce value` or `lib.mkDefault value` to change the priority on any of these definitions.
  ```

* **Hooks** (`preBuild`, …) concatenate; `overrideBuildRustCrateArgs` functions
  concatenate and run after all other settings.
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
(`package.<name>@<version>`, there only with the full version):

* `<name>`: every version of the package `<name>` (the name in `Cargo.toml`,
  with `-`).
* `<name>@<version>`: the versions that match a partial version, like
  `cargo pkgid ring@0.17`: every given part must be equal, a version
  without pre-release also matches pre-releases (`1.2.0` matches
  `1.2.0-alpha`), unlike with `cargo pkgid`.

Cargo's legacy `name:version` form is rejected with a hint to use `@`.

### Build-platform crates

crate2nix builds a crate that is both a normal dependency and a build-time
dependency once, if both uses get the same features and flags. A
`buildPlatform` setting for such a crate makes a second derivation of it, and of
every crate used in both roles that depends on it. For the target, only the
crates that use these during their build (as build dependencies or proc-macros),
and the crates that depend on those, get new derivations; all others stay the
same (same store paths).

A `targetPlatform` setting makes a second derivation in the same way. There, the
one that runs during the build stays the same, and the crate for the target and
the crates for the target that depend on it get new derivations.

If settings make two derivations of a crate, use [crate2nix's
`buildRustCrate`](/crate2nix/30_building/50_build_rust_crate/): nixpkgs' can give
both copies the same hash and file name, and `rustc` can then fail (e.g. with
error E0460, "found possibly newer version of crate") or pick the wrong one.

Cargo's profiles decide between a package setting and `build-override`
by a fixed order (`[profile.*.package.<name>]` wins). Here, a setting for
the crate and one for the role that disagree are a conflict that the user
decides with a priority, see [Merging](#merging).

## Validation and warnings

Errors stop the evaluation. crate2nix reports all invalid keys and layer
settings at once; conflicts and errors of the module system come separately:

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
  | `buildTests`                                                                      | `testBuildOnly`, `runTests`, `checks.tests`; `test.build` for settings   |
  | `useClippy`                                                                       | `checks.clippy.enable`                                                   |

  All of them are reported together:

  ```text
  error: crate2nix: invalid crate2nixConfig:
    * `allCrates.buildPlatform.useClippy` (in `/…/crate2nix-config.nix`) is not an option:
      clippy isn't a setting of the build. It runs as a check of its own: set
      `checks.clippy.enable = true`, see …
    * `dependencyCrates.noSuchThing` (in `/…/crate2nix-config.nix`) is not an option.
    * `crates."my_macros".extraRustcOpt` (in `/…/crate2nix-config.nix`) is not an option.
      Did you mean `crates."my_macros".extraRustcOpts`?
    * `crates."my_macros".features` (in `/…/crate2nix-config.nix`) is not an option:
      crate2nix resolves the features of all crates before building them. Set the features of
      the workspace members with the `rootFeatures` option (or argument), and those of
      dependencies in Cargo.toml.
  ```

  (Wrapped here; each problem is one line.)

* **`checks` and `test.run` of crates that have neither**: only workspace
  members have checks and test runs. A key of `crates` that matches no member,
  but sets either, is an error:

  ```text
  error: crate2nix: invalid crate2nixConfig:
    * `crates."dep".checks.tests` (in `/…/crate2nix-config.nix`): only workspace members
      have checks and test runs, but the key matches only `dep@1.2.3`.
  ```

* **`test.run` settings for a target that a member doesn't have**, e.g.
  `crates.my_server.test.run.integration.apii`: an error when the tests run,
  before the first one. Which targets there are is only known after the test
  build, from its [`tests.json`](/crate2nix/30_building/40_tests/#the-test-targets-file-testsjson):

  ```text
  crate2nix: error: `crates."my_server".test.run.integration.apii` in crate2nixConfig:
  the test build of my_server has no such target. Its targets of this kind: api, fixture.
  ```

  The checks and `runTests` look for the targets of the kinds that they run;
  `runTests` with `targets` only checks those. If `Cargo.toml` has the target,
  but not this test build, e.g. a binary whose `required-features` aren't
  enabled, it is only a warning in the log.

* **Names in `env`** that are arguments of `buildRustCrate` (e.g. `src`) or
  attributes of the derivation (e.g. `name`), as they aren't environment
  variables.

* **Escape hatch**: `overrideBuildRustCrateArgs = attrs: { … }` changes any
  `buildRustCrate` argument, unchecked, as a crate override would. Its name
  says what it is.

**Warnings** point at settings that work but probably aren't meant:

* `-C target-cpu` or `-C target-feature` in `extraRustcOpts` that apply to
  crates built for the build platform, when cross-compiling.
  [`targetPlatform`](#settings-for-the-crates-of-the-target) leaves these crates
  out.
* `checks` and `test.run` settings in the layers for several crates
  (`allCrates`, `localCrates`, `dependencyCrates`) that apply to no workspace
  member: all of those in `dependencyCrates` (unless a member comes from
  out-of-tree sources), and those for a test target that no member has:

  ```text
  evaluation warning: crate2nix: these settings of crate2nixConfig have no effect:
    * `dependencyCrates.checks.tests` (in `/…/crate2nix-config.nix`): only workspace
      members have checks and test runs, and none of them is in `dependencyCrates`.
    * `localCrates.test.run.integration.apii` (in `/…/crate2nix-config.nix`): neither Cargo.nix
      nor the sources have this test target for a workspace member in `localCrates`. Did you
      mean `api`?
  ```

  There is no warning for a target if a member's build may add tests to its
  source: if the member has a crate override, or settings for `src`,
  `patches`, `preConfigure`, `postConfigure`, `preBuild` or
  `overrideBuildRustCrateArgs`, or if `localCratesSrc` returns a derivation.
  (crate2nix doesn't see crate overrides that `buildRustCrateForPkgs` sets
  itself.)

Neither errors nor warnings: settings with `enable = false`, which ask for
nothing, and those that apply to some members only, e.g. a target in
`localCrates` that one member has.

## Compatibility and migration

These ways to configure builds in 0.15 keep working unchanged:

* `build.override { features; crateOverrides; runTests = true|false;
  testCrateFlags; testInputs; testPreRun; testPostRun; }`;
* the `defaultCrateOverrides` argument of `Cargo.nix`.

They are not deprecated, but prefer `crate2nixConfig` for the settings of a project.
`build.override` stays the way to

* build one workspace member with its own features (`rootFeatures` applies to all
  members), or a second time with another profile,
* get "build and test in one derivation", with `runTests = true` and `testInputs`
  etc.

### JSON mode

`lib/build-from-json.nix` takes `crate2nixConfig` and
`crate2nixConfigFile ? src + "/crate2nix-config.nix"` and evaluates them
with the same library, as similarly as feasible:

* The same layers, merging, validation, `baseConfig` and inspection
  (`crate2nixConfig`, `crate2nixConfigCrates`, `crate2nixConfigLayers`).
* `dotCargoConfig` and `skipNestedCrates` apply, and its arguments
  `buildRustCrateForPkgs` and `defaultCrateOverrides` are options, too. The
  other settings of the whole build (features, profiles, target flags, sources)
  don't apply, as cargo resolved the features when generating the JSON and JSON
  mode has no profiles: setting them warns (except `featureUnification =
  "metadata"`, which is what JSON mode does).
* There are no [checks](#checks-in-a-flake) and no `runTests`, only
  `testBuildOnly`: the `checks` and `test.run` settings are ignored. Setting
  them in any layer warns, also in a module shared with `Cargo.nix`, e.g.
  `JSON mode ignores these crate2nixConfig options: localCrates.checks.clippy`.
  A block with `enable = false` doesn't warn, as JSON mode runs no checks and
  no tests anyway.
* **Base configs have JSON variants**: in JSON mode, a base config leaves
  out what JSON mode can't apply. `"0.16"` sets `dotCargoConfig`,
  `localCrates.capLints` and `localCrates.lints`, but neither the profile
  settings nor `featureUnification`, since cargo resolves the features of the
  JSON for the whole workspace anyway, nor `checks.tests`, so it doesn't cause
  a warning. (An internal option,
  `format = "json"`, tells the base configs where they are used; the
  settings are wrapped in `lib.mkIf`, so that the names don't depend on the
  config.)
* `buildPlatform` applies to the crates of its build-platform graph, which
  JSON mode already builds separately, and `targetPlatform` to all other crates.
* `test.build` applies only to the tested workspace member: JSON mode takes
  every dependency of a test build from its one shared graph (in `Cargo.nix`,
  it applies to every crate of the test graph).
* Unless a module sets them, the options that don't apply read as `Cargo.nix`'s
  defaults (`resolverVersion` as `"2"`), so that modules shared with `Cargo.nix`
  can read them.

### `crateConfig` and `crate-config.nix`

crate2nix 0.9 to 0.15 accepted a `crateConfig` argument and ignored it. Since
0.16, passing it is an error. Development versions before 0.16 gave it a meaning
and read a `crate-config.nix`, which isn't read any more. The equivalents:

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

`pkgs.defaultCrateOverrides` (or your own) still apply, after the config inside
`buildRustCrate`, see [Merging](#merging).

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

## Evaluation cost

Without a config, nothing changes. A config costs a few hundredths of a second
per `Cargo.nix` call: evaluating the modules, checking them, and merging the
settings. That depends on the number of `crates` entries, not on the size of the
workspace. After that, applying the settings to a crate is a lookup.

For a generated workspace with 60 members (103 crates), a config with 42 crate
entries added 39% to the function calls for evaluating `allWorkspaceMembers` and
13% for evaluating the `build` of every member, including the evaluation of the
packages that it adds to `nativeBuildInputs`. With 20 entries that only set test
and check options, it was 18% and 5%.

## Not implemented yet

These parts of the design don't exist yet. Setting their options is an error.

* **Your own checks** (`checks.<name>.check`), see
  [Checks](/crate2nix/30_building/50_checks/#not-implemented-yet).
* **Named variants** (`variants.<name>`) of the members with other features or
  another profile. Until then, use `build.override { features = …;
  cargoProfile = …; }`.

Checks, `runTests` and `test.run` in [JSON mode](#json-mode) are missing, too.
