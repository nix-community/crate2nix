---
title: Test binaries and runners
description: Build the test executables without running them, run selected tests, in a NixOS VM, or outside of Nix to update snapshots.
---

Sometimes you want the test executables themselves, not their results: to run
integration tests in a NixOS VM test or against a database service, to run
them on another machine, or to get the equivalent of `cargo build --tests` or
`cargo test --no-run`.

## `testBuildOnly` on workspace members and the root crate

Next to `build`, `rootCrate` and every entry of `workspaceMembers` have a
`testBuildOnly` attribute. It builds the crate's test targets with its
`dev-dependencies` but doesn't run them:

```bash
nix build -f Cargo.nix workspaceMembers.my_server.testBuildOnly
ls result/tests
# my_server-1f0c9a2e5d  my-cli-7b3d1e0412  api-c2a95f1123  (one executable per test target)
```

The output contains:

| Path         | Content                                                                                                                                                                                                                                                                              |
| :----------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests/`     | One executable per test target (of libtest, except for [`harness = false`](/crate2nix/37_testing/20_tests/#tests-without-libtests-harness)): the unit tests of the library and of each binary, and each integration test in `tests/`. These are the executables that the checks run. |
| `bin/`       | The crate's normal binaries, so that integration tests can find them through `CARGO_BIN_EXE_<name>`, as with cargo (with a recent nixpkgs).                                                                                                                                          |
| `tests.json` | The target name and kind of each executable in `tests/`, see [below](#the-test-targets-file-testsjson).                                                                                                                                                                              |

The JSON output (`lib/build-from-json.nix`) also has a `testBuildOnly` attribute,
but without `tests.json`, and its executables keep the names that
`buildRustCrate` gives them.

Settings only for compiling the tests go into `test.build` of
[crate2nixConfig](/crate2nix/30_building/20_crate2nix_config/), e.g.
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

## Example: running integration tests in a NixOS VM test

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

## A runner: a test in a NixOS VM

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
  `tests` or [`testTargets`](/crate2nix/37_testing/10_checks/#one-derivation-per-test-target)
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
  before. [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode) ignores them, with a warning.

The VM test needs Linux with KVM; make the runner conditional on other
platforms, e.g. `runner = lib.mkIf pkgs.stdenv.hostPlatform.isLinux …`.

## Running selected tests: `runTests`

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
  # Also: preRun, postRun, name, engine ("libtest" or "nextest").
}
```

The settings of crate2nixConfig's `test.run` apply first, then these. Setup
hooks in `inputs` see `env`, and `preRun` runs after them, see
[A test that needs a database](/crate2nix/37_testing/20_tests/#a-test-that-needs-a-database). Unknown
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

## Semantics

* The test executables are built like `cargo test --no-run` builds them:
  `rustc --test` for the library, every binary and every integration test,
  with the features of the `Cargo.nix` and the crate's `dev-dependencies`
  linked in.
* Only the tests of the selected crate itself are built, not those of its
  dependencies, as with `cargo test -p <name>`.
* `testBuildOnly` has the settings of the test build that the checks run, e.g.
  the [profile of the tests](/crate2nix/32_configuring/60_profiles/#the-profile-of-the-tests)
  (`testCargoProfile`, `test` instead of `dev`), and tests always unwind. It is
  the same derivation, unless the
  `doctests` check is enabled, whose test build also has the doctests.
* Like `build`, `testBuildOnly` takes overrides, e.g.
  `testBuildOnly.override { features = [ "postgres" ]; }` for the tests with
  other features.
* With [`featureUnification = "workspace"`](/crate2nix/32_configuring/20_feature_unification/),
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

## Updating snapshot tests (insta)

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
