---
title: Rust tests
---

crate2nix runs the tests of your workspace members as
[checks](/crate2nix/37_testing/10_checks/): derivations of their own, which
you enable and configure in
[crate2nixConfig](/crate2nix/30_building/20_crate2nix_config/), usually in
`crate2nix-config.nix` next to `Cargo.nix`.

## Running rust tests

Enable the `tests` check for your crates (the [base
config](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig)
`"0.16"` does that for all workspace members), and set what the tests need:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  baseConfig = "0.16"; # or: localCrates.checks.tests.enable = true;

  crates.my_server.test.run."*" = {
    inputs = [ pkgs.cowsay ];
    env.RUST_LOG = "debug";
    flags = [ "--skip" "slow" ];
    preRun = "mkdir -p tests/output";
  };
}
```

```bash
nix build -f Cargo.nix workspaceMembers.my_server.checks.tests
nix build -f Cargo.nix allWorkspaceMembersChecks  # of all members
```

In a flake, use `checks = cargoNix.checks;`, so that `nix flake check` runs
them. The tests are derivations of their own: a failing test doesn't keep you
from building the crate. The `tests` check runs the unit tests of the library
and of the binaries and the integration tests, like `cargo test --lib --bins
--test '*'`, in one derivation whose output is the log. See
[Checks](/crate2nix/37_testing/10_checks/) for the other checks, e.g. clippy.

## Choosing which tests run

[`test.run`](/crate2nix/90_reference/30_options/#testrun)
applies to all tests of a crate (`test.run."*"`), to the tests of a
kind (`test.run.<kind>."*"`) or to one target (`test.run.<kind>.<target>`).
The kinds:

| Kind          | Like cargo's | Runs                                                   |
| :------------ | :----------- | :----------------------------------------------------- |
| `lib`         | `--lib`      | the unit tests of the library                          |
| `bins`        | `--bins`     | the unit tests of every binary                         |
| `integration` | `--test '*'` | the integration tests (the files in `tests/`)          |
| `doc`         | `--doc`      | the doctests of the library, see [Doctests](#doctests) |

`enable = false` leaves tests out of the check, e.g. integration tests that
need a database and run elsewhere:

```nix
# crate2nix-config.nix
{
  crates.my_server.test.run.integration."*".enable = false;
  # Or a single one:
  crates.my_server.test.run.integration.needs_network.enable = false;
}
```

The same levels take `inputs`, `env`, `flags`, `preRun` and `postRun`; the
more specific ones add to or override the more general ones. A target that
the member doesn't have is an error, which lists the ones it has, see
[Validation and
warnings](/crate2nix/90_reference/40_crate2nix_config_semantics/#validation-and-warnings).
[A test that needs a
database](#a-test-that-needs-a-database), below,
shows setup hooks such as `postgresqlTestHook` and fixtures in a source of
their own (`test.build.src`).

When the build platform can't run the tests (cross-compiling), the `tests`
and `doctests` checks don't exist, see [Checks:
semantics](/crate2nix/37_testing/10_checks/#semantics).

## A test that needs a database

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
  there. With [`runTests`](/crate2nix/37_testing/30_test_binaries/#running-selected-tests-runtests),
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

## Tests without libtest's harness

An integration test with `harness = false` in `Cargo.toml` is a program with a
`main` function of its own, e.g. with
[libtest-mimic](https://docs.rs/libtest-mimic):

```toml
[[test]]
name = "custom"
harness = false
```

As with `cargo test`, it runs once and its exit code decides. Its arguments are
the `flags` of `test.run`, also those for all targets, e.g. in
`test.run."*".flags`: a program that doesn't know them may fail. As with cargo,
it doesn't run with `test = false` or if its `required-features` aren't enabled.
With [cargo-nextest](/crate2nix/37_testing/35_nextest/), it runs in the same way, unless
the target itself has `engine = "nextest"`.

This needs crate2nix's
[`buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/) and a `Cargo.nix`
generated by a crate2nix that records `harness`. With nixpkgs' `buildRustCrate`,
these tests are compiled with libtest's harness, which finds no tests in them:
they **don't run**, and the evaluation warns about it. With an older `Cargo.nix`,
they don't run either, without a warning; regenerate it.

## Doctests

The `doctests` check runs the code examples in the documentation comments of
the library, like `cargo test --doc`. Doctests need [crate2nix's
`buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/). The base
config `"0.16"` uses it for a `Cargo.nix` generated with
[`--no-embed-lib`](/crate2nix/30_building/20_crate2nix_config/#shipped-with-crate2nix-or-embedded);
otherwise set `buildRustCrateForPkgs` to it, e.g. in a flake:

```nix
cargoNix = pkgs.callPackage ./Cargo.nix {
  crate2nixConfig = {
    baseConfig = "0.16";
    # Not needed for a Cargo.nix generated with `--no-embed-lib`.
    buildRustCrateForPkgs = crate2nix.tools.${system}.buildRustCrateForPkgs;
    localCrates.checks.doctests.enable = true;
  };
};
# cargoNix.workspaceMembers.my_server.checks.doctests
```

With nixpkgs' `buildRustCrate`, evaluating the check is an error that explains
how to switch. With the `tests` check, both share one test
build, so nothing compiles twice. Failing doctests fail the check, and the
output of `rustdoc --test` is its log.

* Doctests are only run for the library target of the crate, as with cargo.
  A crate without a library, or with `doctest = false` in its `[lib]` section,
  has no doctests; its check succeeds.
* crate2nix runs `rustdoc --test` on the library's root file with the same
  edition, features, `--cfg` flags from the build script and `--extern` flags
  as the library's test build, plus the library itself and the crate's
  `dev-dependencies`, as cargo does.
* `rustdoc` compiles and links every doctest, so it needs a linker and must
  come from the same toolchain as `rustc`. Both come from the toolchain of
  `buildRustCrateForPkgs`; nixpkgs' `rustc`, rust-overlay and fenix toolchains
  include `rustdoc`. See
  [custom toolchains](/crate2nix/35_toolchains/20_custom_toolchains/).
* `no_run` doctests are compiled but not run, `compile_fail` doctests must fail
  to compile and `ignore` doctests are skipped, as with cargo.
* The `flags` of `test.run` for the doctests (`test.run."*"`,
  `test.run.doc."*"`) are passed via `rustdoc --test-args`, so filters such as
  `[ "--skip" "slow" ]` apply to them, too. `inputs`, `env`, `preRun` and
  `postRun` apply as for the other tests.
* As with cargo, which passes `RUSTDOCFLAGS` rather than `RUSTFLAGS` to
  rustdoc, the library's `extraRustcOpts`, including the rustflags of
  [`.cargo/config.toml`](/crate2nix/32_configuring/70_cargo_config/), are not
  passed to rustdoc, but its `rustdocflags` are (with `dotCargoConfig`). The
  `[env]` variables of `.cargo/config.toml` are set for rustdoc, as with
  cargo.
* The doctests run in a read-only copy of the crate's directory, so the tests
  are named like with cargo, e.g. `src/lib.rs - parse (line 12)`. They get
  the environment variables that cargo sets (`OUT_DIR`, `CARGO_MANIFEST_DIR`
  and the other `CARGO_*` variables, pointing to copies of the directories)
  and those that the build script sets with `cargo:rustc-env`, and link with
  the native libraries that the build found (e.g. those in `buildInputs` of
  the crate). Other environment variables of the build, e.g. `env` of the
  crate in crate2nixConfig, are not passed on; set them in `test.run.doc."*".env`
  if the library needs them at compile time (`env!`).
* Doctests are compiled by `rustdoc` when they run, as with cargo, so there
  are no doctest executables in `tests/` or `tests.json` of the test build.

## Building the test binaries

To build the test executables without running them, e.g. to run them in a
NixOS VM test, see [Test binaries and runners](/crate2nix/37_testing/30_test_binaries/).

## Fixtures and `CARGO_MANIFEST_DIR`

Tests often find their fixtures with the crate's directory, as cargo sets it:

```rust
let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/input.txt");
```

* When the tests of a workspace member or another local crate are compiled,
  `CARGO_MANIFEST_DIR` is the crate's directory in its source in the Nix
  store, e.g. `/nix/store/…-source/crates/my_server`, which still exists when
  the test executables run: in the checks, `runTests` or a VM test. The build
  script still gets the build directory, so files that it generates there are
  not in that directory. Before, `env!("CARGO_MANIFEST_DIR")` was the
  temporary build directory of the test build, which the tests found only if
  their run happened to have a copy of the source at the same path.
  Setting [crate2nixConfig's](/crate2nix/30_building/20_crate2nix_config/)
  [`test.manifestDirInStore`](/crate2nix/90_reference/30_options/#testmanifestdirinstore)
  to `false` keeps the build directory, e.g. for a
  macro that reads files the build created there. Dependencies, their tests
  and the normal and release builds of a crate are not affected.
* When the tests run (the checks, `runTests`), `CARGO_MANIFEST_DIR` is set to
  the directory they run in, a writable copy of the crate's source, as `cargo
  test` sets it to the crate's directory and runs the tests there. So
  `std::env::var("CARGO_MANIFEST_DIR")` finds files that tests created, and
  tests that write next to their fixtures (e.g. snapshots) can.
* So write with the run-time value: the store directory of
  `env!("CARGO_MANIFEST_DIR")` is read-only, so a test that writes there
  fails. (Before, on Linux, `env!("CARGO_MANIFEST_DIR")` happened to be the
  writable copy the tests ran in.) If you can't change such tests, set
  `test.manifestDirInStore = false`.
* For [insta](https://insta.rs), `INSTA_WORKSPACE_ROOT` is set to that
  directory, too, since insta would otherwise run `cargo metadata`, which
  isn't there, and `INSTA_UPDATE` to `no`, as on CI: a snapshot that doesn't
  match fails the test with its diff, and no `.snap.new` files are written.
  Both can be overridden with `env` in `test.run` or `runTests`.

## Tests as part of the build

Prefer the checks above: they don't keep you from building the crate. If the
build itself should fail when a test fails, crate2nixConfig has no option for
that; override the build with `runTests`:

```nix
cargoNix.rootCrate.build.override {
  runTests = true;
  testInputs = [ pkgs.cowsay ];
  testCrateFlags = [ "--skip" "slow" ];
  testPreRun = "export RUST_LOG=debug";
}
```

The settings under `test.run` of crate2nixConfig don't apply here; use these
arguments:

* `testInputs`: packages that the tests need.
* `testCrateFlags`: arguments for the test executables.
* `testPreRun`, `testPostRun`: bash snippets that run directly before and after the
  test command, in the same shell. For example, `set +e` in `testPreRun` (and
  `set -e` in `testPostRun`) lets the build succeed, and be cached, even if a test
  fails.

The tests run in the `buildPhase`, so setup hooks of `preCheck` don't run.
When cross-compiling, the tests are skipped, without an error, if the build
platform can't execute them. The derivation that runs them is the `test`
attribute of the result, and its test build `test.testCrate`
([#482](https://github.com/nix-community/crate2nix/pull/482)); with
`runTests = true`, that is the same derivation as `testBuildOnly` when both are
called with the same arguments.
`runTests = true` runs the unit and integration tests, not the doctests.

### Only some kinds of tests

`runTests` also takes a list of kinds, like cargo's target selection flags and
named as the kinds of `test.run`: `"lib"`, `"bins"`, `"integration"` and
`"doc"` (the doctests, with crate2nix's `buildRustCrate`):

```nix
# Only the unit tests, e.g. when the integration tests need a database and
# run elsewhere.
cargoNix.rootCrate.build.override { runTests = [ "lib" "bins" ]; }
```

`runTests = true` is `[ "lib" "bins" "integration" ]`; `false` and `[ ]` run no
tests, and any other kind is an evaluation error. A kind without targets is
not an error. `testCrateFlags` go to every test executable that runs, and to
the doctests via `rustdoc --test-args`. With
[crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/),
the test build then builds only the test executables of the selected kinds,
and only what they need, like `cargo test --lib` etc. (as with cargo, unit
tests then don't get `CARGO_BIN_EXE_<name>`), so `test.testCrate` is not
`testBuildOnly`; with nixpkgs', it builds all of them. The JSON output (`lib/build-from-json.nix`) doesn't
support `runTests`.
