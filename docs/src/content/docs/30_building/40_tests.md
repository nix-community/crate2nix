---
title: Rust tests
---

crate2nix runs the tests of your workspace members as
[checks](/crate2nix/30_building/50_checks/): derivations of their own, which
you enable and configure in
[crate2nixConfig](/crate2nix/30_building/36_crate2nix_config/), usually in
`crate2nix-config.nix` next to `Cargo.nix`.

## Running rust tests

Enable the `tests` check for your crates (the [base
config](/crate2nix/30_building/36_crate2nix_config/#base-configs-baseconfig)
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
[Checks](/crate2nix/30_building/50_checks/) for the other checks, e.g. clippy.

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
warnings](/crate2nix/30_building/36_crate2nix_config/#validation-and-warnings).
[A test that needs a
database](/crate2nix/30_building/36_crate2nix_config/#a-test-that-needs-a-database)
shows setup hooks such as `postgresqlTestHook` and fixtures in a source of
their own (`test.build.src`).

When the build platform can't run the tests (cross-compiling), the `tests`
and `doctests` checks don't exist, see [Checks:
semantics](/crate2nix/30_building/50_checks/#semantics).

## Doctests

The `doctests` check runs the code examples in the documentation comments of
the library, like `cargo test --doc`. Doctests need [crate2nix's
`buildRustCrate`](/crate2nix/30_building/50_build_rust_crate/). The base
config `"0.16"` uses it for a `Cargo.nix` generated with
[`--no-embed-lib`](/crate2nix/30_building/36_crate2nix_config/#shipped-with-crate2nix-or-embedded);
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
  [custom toolchains](/crate2nix/35_toolchains/10_custom_toolchains/).
* `no_run` doctests are compiled but not run, `compile_fail` doctests must fail
  to compile and `ignore` doctests are skipped, as with cargo.
* The `flags` of `test.run` for the doctests (`test.run."*"`,
  `test.run.doc."*"`) are passed via `rustdoc --test-args`, so filters such as
  `[ "--skip" "slow" ]` apply to them, too. `inputs`, `env`, `preRun` and
  `postRun` apply as for the other tests.
* As with cargo, which passes `RUSTDOCFLAGS` rather than `RUSTFLAGS` to
  rustdoc, the library's `extraRustcOpts`, including the rustflags of
  [`.cargo/config.toml`](/crate2nix/30_building/65_cargo_config/), are not
  passed to rustdoc. `build.rustdocflags` isn't applied (yet). The `[env]`
  variables of `.cargo/config.toml` are set for rustdoc, as with cargo.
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

## Building the test binaries without running them

Sometimes you want the test executables themselves, not their results: to run
integration tests in a NixOS VM test or against a database service, to run
them on another machine, or to get the equivalent of `cargo build --tests` or
`cargo test --no-run`.

### `testBuildOnly` on workspace members and the root crate

Next to `build`, `rootCrate` and every entry of `workspaceMembers` have a
`testBuildOnly` attribute. It builds the crate's test targets with its
`dev-dependencies` but doesn't run them:

```bash
nix build -f Cargo.nix workspaceMembers.my_server.testBuildOnly
ls result/tests
# my_server-1f0c9a2e5d  my-cli-7b3d1e0412  api-c2a95f1123  (one executable per test target)
```

The output contains:

| Path         | Content                                                                                                                                                                         |
| :----------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `tests/`     | One libtest executable per test target: the unit tests of the library and of each binary, and each integration test in `tests/`. These are the executables that the checks run. |
| `bin/`       | The crate's normal binaries, so that integration tests can find them through `CARGO_BIN_EXE_<name>`, as with cargo (with a recent nixpkgs).                                     |
| `tests.json` | The target name and kind of each executable in `tests/`, see [below](#the-test-targets-file-testsjson).                                                                         |

The JSON output (`lib/build-from-json.nix`) also has a `testBuildOnly` attribute,
but without `tests.json`, and its executables keep the names that
`buildRustCrate` gives them.

Settings only for compiling the tests go into `test.build` of
[crate2nixConfig](/crate2nix/30_building/36_crate2nix_config/), e.g.
`crates.my_server.test.build.buildInputs = [ pkgs.openssl ];`. They never
change `build`.

To get the equivalent of `cargo build --bins --lib --tests`
([#196](https://github.com/nix-community/crate2nix/issues/196)), build both:

```nix
{
  packages.my_server = cargoNix.workspaceMembers.my_server.build;
  packages.my_server-tests = cargoNix.workspaceMembers.my_server.testBuildOnly;
}
```

### Example: running integration tests in a NixOS VM test

Disable the integration test in the `tests` check
(`crates.my_server.test.run.integration.api.enable = false;`) and run it in
the VM:

```nix
let
  tests = cargoNix.rootCrate.testBuildOnly;
in
pkgs.testers.runNixOSTest {
  name = "my-server-integration";
  nodes.machine = {
    services.postgresql.enable = true;
  };
  testScript = ''
    machine.wait_for_unit("postgresql.service")
    # The file name has a hash suffix, as with cargo; tests.json has the target name.
    api = machine.succeed(
        "${pkgs.jq}/bin/jq -r 'to_entries[] | select(.value.name == \"api\") | .key' ${tests}/tests.json"
    ).strip()
    machine.succeed(f"${tests}/tests/{api} --test-threads=1")
  '';
}
```

### Running selected tests: `runTests`

To run a group of tests of `testBuildOnly` together in a derivation of their
own, e.g. integration tests that share a service, while the `tests` check
leaves them out, call `runTests` of a workspace member (or of the root
crate). It runs them like
the checks: the crate's binaries in `target/debug` (for `CARGO_BIN_EXE_<name>`),
a writable copy of the source that the tests are compiled from
(`test.build.src`, if set), the log as the output, in the `checkPhase` with
`runHook preCheck` and `runHook postCheck`.

```nix
{ pkgs, cargoNix }:
cargoNix.workspaceMembers.my_server.runTests {
  # The kinds of tests, as in `test.run`: "lib", "bins", "integration",
  # "doc". Default: the first three.
  kinds = [ "integration" ];
  # Only these targets (default: all of the kinds), also ones that the
  # config's `test.run` disables.
  targets = [ "api" ];
  # The hook starts a server with the database PGDATABASE, and sets PGHOST and
  # PGUSER (only on Linux).
  inputs = [ pkgs.postgresql pkgs.postgresqlTestHook ];
  env.PGDATABASE = "api_test";
  flags = [ "--test-threads=1" ];
  # Also: preRun, postRun, name.
}
```

The settings of crate2nixConfig's `test.run` apply first, then these. Setup
hooks in `inputs` see `env`, and `preRun` runs after them, see
[A test that needs a database](/crate2nix/30_building/36_crate2nix_config/#a-test-that-needs-a-database). Unknown
kinds and targets, and `targets = [ ]`, are errors, and so is a selected target
that isn't among the test executables when the tests run (buildRustCrate names
integration tests after their file, e.g. `tests/api_test.rs` for a `[[test]]`
called `api`), so that `runTests` never succeeds without running what was
selected. So is `runTests` when the build platform can't run the tests
(cross-compiling). The targets known up front: the targets of `integration` are the integration
tests that `crate2nix generate` writes into `Cargo.nix` (`testTargets`), those
of `bins` the binaries, those of `lib` and `doc` the library. `runTests` runs
the same test build as the checks, so nothing compiles again; `"doc"` needs
crate2nix's `buildRustCrate`. Not yet in JSON mode.

### Semantics

* The test executables are built like `cargo test --no-run` builds them:
  `rustc --test` for the library, every binary and every integration test,
  with the features of the `Cargo.nix` and the crate's `dev-dependencies`
  linked in.
* Only the tests of the selected crate itself are built, not those of its
  dependencies, as with `cargo test -p <name>`.
* `testBuildOnly` has the settings of the test build that the checks run, e.g.
  the [cargo profile](/crate2nix/30_building/60_profiles/) `test` instead of
  `dev`, and tests always unwind. It is the same derivation, unless the
  `doctests` check is enabled, whose test build also has the doctests.
* Like `build`, `testBuildOnly` takes overrides, e.g.
  `testBuildOnly.override { features = [ "postgres" ]; }` for the tests with
  other features.
* With [`featureUnification = "workspace"`](/crate2nix/30_building/25_feature_unification/),
  `testBuildOnly` shares the test feature set and the dependency builds of all
  members, exactly like the checks.
* Cross-compilation: the executables are built for the host platform, even when
  the build platform can't execute them, e.g. to copy them to a device or into
  a VM. The checks and `runTests` only run the tests if the build platform can
  execute them.
* Like cargo, the executables in `tests/` are named `<name>-<hash>`, so scripts
  work the same with cargo and crate2nix. The hash is stable for a given crate,
  target and kind, but isn't the same as cargo's.
  [`tests.json`](#the-test-targets-file-testsjson) maps the file names to the
  targets. When the checks run them, crate2nix copies them to
  `target/debug/`, so `std::env::current_exe()` doesn't point into the store.
  The crate's binaries go next to them: with crate2nix's `buildRustCrate`,
  those of the test build, so running the tests doesn't need the normal build
  of the crate; with nixpkgs' `buildRustCrate`, those of the normal build.
* `allWorkspaceMembersTestBuildOnly` builds the test executables of all
  members, sharing the crates they have in common, see [Checking all
  workspace members](/crate2nix/30_building/10_building_binaries/#checking-all-workspace-members).

### Fixtures and `CARGO_MANIFEST_DIR`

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
  Setting [crate2nixConfig's](/crate2nix/30_building/36_crate2nix_config/)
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

### Updating snapshot tests (insta)

Snapshot tests, e.g. with [insta](https://insta.rs), write new snapshots
into the source, which a build in Nix can't. `testRunner` of a workspace
member (or of the root crate) is a program that runs the test executables
(those of `testBuildOnly`) outside of Nix, in the crate's directory in your checkout:

```bash
# In the checkout, e.g. with `packages.my-server-tests = cargoNix.workspaceMembers.my-server.testRunner;`
# in a flake:
nix run .#my-server-tests
# Arguments go to each test executable, e.g. a filter:
nix run .#my-server-tests -- parse
# Or without a flake:
nix run -f Cargo.nix workspaceMembers.my-server.testRunner
```

Then review the new snapshots as with cargo, e.g. with `cargo insta review`
(or `cargo insta accept`), which only needs the `.snap.new` files.

* It runs the unit tests of the library and the binaries and the integration
  tests, in this order, all of them also after a failure, and fails if one
  did, so that all
  new snapshots are written in one run. Environment variables are passed on,
  e.g. `INSTA_UPDATE=always` to write the `.snap` files directly or
  `INSTA_FORCE_PASS=1` to not fail. As with `cargo test`, insta writes
  `.snap.new` files unless `CI` is set.
* The checkout is the first directory from the current directory upwards that
  has `Cargo.lock` and the crate at its path relative to `Cargo.nix`, with
  the crate's name in `[package]` (so not e.g. a nested workspace for
  fuzzing), so it works from anywhere in the checkout. Set
  `CRATE2NIX_WORKSPACE_ROOT` to the directory of `Cargo.nix` otherwise.
* The tests run in the crate's directory with `CARGO_MANIFEST_DIR` set to it.
  `INSTA_WORKSPACE_ROOT` is set to it, too, unless you set it: crate2nix
  compiles the crate in its directory, so the paths of the source files
  (`file!()`), which insta resolves against its workspace root, are relative
  to the crate's directory, while cargo makes them relative to the workspace
  root. For the same reason, the `source:` of new snapshots is e.g.
  `tests/api.rs` instead of `crates/my-server/tests/api.rs`; insta doesn't
  compare it. Inline snapshots (`.pending-snap` files) are written next to
  the source file, too, but haven't been tested with `cargo insta` for
  crates that aren't at the workspace root.
* insta reads its configuration (`insta.yaml`, `.config/insta.yaml`) in
  `INSTA_WORKSPACE_ROOT`, so the crate's directory: for a crate that isn't at
  the workspace root, move or link it there, or use environment variables
  such as `INSTA_UPDATE` instead.
* The test executables come from the store: they are those of the last Nix
  build, so build after changing the code, e.g. with `nix run`, which does.
  They run from copies in a temporary directory, next to the crate's
  binaries, so they don't write into `target/`.
* The `inputs` of `test.run` are on the `PATH`, and the variables of
  `test.run."*".env` are set unless they are already. Other `test.run`
  settings (`enable`, `flags`, `preRun`, settings of kinds and targets) don't
  apply.
* Doctests don't run. For a crate whose tests can't run on the build platform
  (cross-compilation), or that isn't in the directory of `Cargo.nix`, the
  runner only fails with the reason.

## The test targets file: `tests.json`

The test executables of all kinds end up in the same `tests/` directory of the
test build, as they do in cargo's `target/debug/deps`, and are named
`<target name>-<hash>` as there. Like cargo, which reports the kind of each
target in its JSON messages, crate2nix records the targets next to the
executables in `tests.json`:

```json
{
  "api-c2a95f1123": { "name": "api", "kind": "test" },
  "my-cli-7b3d1e0412": { "name": "my-cli", "kind": "bin" },
  "my_server-1f0c9a2e5d": { "name": "my_server", "kind": "lib" },
  "my_server-90ab3c7f21": { "name": "my_server", "kind": "bin" }
}
```

The keys are the file names in `tests/`, `name` is the name of the target and
`kind` its kind, as cargo calls them (`lib`, `bin`, `test`). The hash is stable
for a given build of the crate, target and kind, but isn't the same as cargo's.
On platforms whose executables have an extension, e.g. `.exe`, it stays at the
end of the file name. With older nixpkgs, `buildRustCrate` names the
integration test `tests/<dir>/main.rs` `<dir>_main` instead of `<dir>`.
The checks use `tests.json` to pick the executables to run, and you can use it
in your own scripts, e.g. to run only the integration tests of
[`testBuildOnly`](#testbuildonly-on-workspace-members-and-the-root-crate) in a VM:

```nix
let
  tests = cargoNix.rootCrate.testBuildOnly;
in
pkgs.testers.runNixOSTest {
  name = "my-server-integration";
  nodes.machine = { services.postgresql.enable = true; };
  testScript = ''
    machine.wait_for_unit("postgresql.service")
    machine.succeed("""
      cd ${tests}/tests
      for t in $(${pkgs.jq}/bin/jq -r 'to_entries[] | select(.value.kind == "test") | .key' ../tests.json); do
        ./$t --test-threads=1
      done
    """)
  '';
}
```

crate2nix knows the library and binary targets from `Cargo.toml` and the
build; every other executable is an integration test. If an integration test
has the same name as a binary, e.g. `src/main.rs` of crate `foo` and
`tests/foo.rs` (or `tests/foo/main.rs`), the test build fails with an error
that names the binary, since `buildRustCrate` builds both test executables to
the same file. Names that only differ in `-` and `_` collide as well. Rename
the integration test to fix that.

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
[crate2nix's `buildRustCrate`](/crate2nix/30_building/50_build_rust_crate/),
the test build then builds only the test executables of the selected kinds,
and only what they need, like `cargo test --lib` etc. (as with cargo, unit
tests then don't get `CARGO_BIN_EXE_<name>`), so `test.testCrate` is not
`testBuildOnly`; with nixpkgs', it builds all of them. The JSON output (`lib/build-from-json.nix`) doesn't
support `runTests`.
