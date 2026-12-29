---
title: cargo-nextest
description: Run the tests of workspace members with cargo-nextest instead of libtest.
---

[cargo-nextest](https://nexte.st) runs each test in a process of its own and
the tests of all test executables in parallel, with retries, timeouts and
filters. The [checks](/crate2nix/37_testing/10_checks/) `tests` and `testTargets` and
[`runTests`](/crate2nix/37_testing/30_test_binaries/#running-selected-tests-runtests)
use it with `test.engine`:

```nix
# crate2nix-config.nix
{
  localCrates.checks.tests.enable = true;
  localCrates.test.engine = "nextest";

  # Optional: the content of nextest.toml, or a path such as
  # `./.config/nextest.toml`.
  localCrates.test.nextest.config.profile.default = {
    retries = 2;
    slow-timeout = { period = "60s"; terminate-after = 2; };
  };
}
```

`test.engine` chooses **how** tests run, `checks.tests`,
`checks.testTargets` or `checks.testGroups` **how they are divided** into
derivations; both engines work with the first two, [groups](#groups) need
cargo-nextest. The test executables are those of
[`testBuildOnly`](/crate2nix/37_testing/30_test_binaries/), so switching the engine compiles
nothing again, and no cargo runs in the sandbox: crate2nix tells cargo-nextest
what it would ask cargo.

## Options

| Option                             | Type                  | Default                 | Meaning                                                         |
| :--------------------------------- | :-------------------- | :---------------------- | :-------------------------------------------------------------- |
| `test.engine`                      | string                | `"libtest"`             | `"libtest"` or `"nextest"`                                      |
| `test.run.<kind>.<target>.engine`  | `null` or string      | `null` (`test.engine`)  | another engine for a target (also `test.run.<kind>."*"`)        |
| `test.nextest.package`             | `null` or a package   | `pkgs.cargo-nextest`    | the cargo-nextest to use                                        |
| `test.nextest.config`              | path or attribute set | `{ }`                   | [nextest.toml](https://nexte.st/docs/configuration/)            |
| `test.nextest.profile`             | string                | `"default"`             | the profile in the configuration, not that of cargo             |

`runTests` takes `engine`, too.

* Set `localCrates.test.engine = lib.mkDefault "nextest";` if some members should
  run with another engine (`crates.my_lib.test.engine = "libtest";`): without
  `mkDefault`, the two settings are a conflict.
* `config` of `localCrates` and `crates.<member>` merge. Of the matching
  `overrides`, the first with a setting decides for cargo-nextest, so those of the
  more specific layer, `crates.<member>`, come first. The same applies to the
  wrapper scripts in `profile.<name>.scripts`. A file (a path or a derivation)
  doesn't merge: together with `config` in another layer, it is an error.
* All matching setup scripts run, in the order in which `scripts.setup` defines
  them. In an attribute set, that is the alphabetical order of their names, whatever
  the layer; a configuration file keeps its own order.
* There is no option for arguments of cargo-nextest, as some would leave
  tests out unnoticed. Retries, timeouts, the output and the number of threads are
  settings of the profile; for ignored tests, see `flags` below.

* Without `config`, cargo-nextest reads `.config/nextest.toml` in the crate's
  directory. That is the one of the workspace only for the root crate; for the other
  members, set `localCrates.test.nextest.config = ./.config/nextest.toml;`.
* All tests of a `cargo nextest run` run, also after a failure (`fail-fast =
  false`), since the log is all that a failed derivation leaves. `fail-fast` in
  your configuration overrides that. A failure in a target that runs on its own,
  before the others (with `preRun` or `postRun`, or with libtest), still ends
  the check, as with libtest.
* Filtersets in `config` can name all workspace members and their
  test targets, and `deps()` and `rdeps()` know the dependencies between
  members. Any other package, such as a dependency from crates.io, is an error of
  cargo-nextest (`operator didn't match any packages`).
* Adding, removing or renaming a test target in one member doesn't run the
  cargo-nextest checks of other members again, unless their filtersets, those in
  `config` and of their [groups](#groups), may name it. A check gets the packages and
  targets of other members whose names occur anywhere in the text of these. It gets all
  of them, and then also runs again after a change to the dependencies between members, with:
  * a pattern for packages or targets, e.g. `binary(api*)` or `package(/^my_/)`. Patterns
    for tests, e.g. `test(/^db::/)`, are fine; only together with `binary`, `binary_id` or
    `package`, a pattern after a second parenthesis counts, too: `test(/^(a|b.*)$/)`,
  * `deps()` or `rdeps()`, or escapes such as `\u0061` in the configuration file,
  * a `config` that is a derivation or a string rather than a path or an attribute set,
  * no `config`, but [groups](#groups) or a root crate, and a `.config/nextest.toml` in the
    crate's directory, or a source that isn't a directory, e.g. an archive.
* Without `config` and groups, a `.config/nextest.toml` in the directory of a member other
  than the root crate can't name other members.
* A `.config/nextest.toml` that `preRun` writes is not seen when choosing these names.
* The checks of one member share one test build: after a change to any of its
  test targets, all of them run again.

## How `test.run` applies

[`test.run`](/crate2nix/37_testing/20_tests/#choosing-which-tests-run) means the same with both
engines as far as possible:

* `enable`, `inputs` with their setup hooks such as `postgresqlTestHook`, and
  `runner` don't change.
* **`env`**: each test gets the variables of its target. All targets still run
  in one `cargo nextest run`: a small script sets the variables and then becomes the
  test executable (`exec`), so signals, timeouts and
  `std::env::current_exe()` work as without it.
* **`flags`** are arguments of libtest, and cargo-nextest does itself what most of them
  ask for. These work, per target:

  | Flag                                    | With cargo-nextest                                                                     |
  | :-------------------------------------- | :------------------------------------------------------------------------------------- |
  | `--skip <text>`, `<text>`, `--exact`    | choose the tests, with libtest's rules                                                 |
  | `--ignored`, `--include-ignored`        | run only or also the ignored tests                                                     |
  | `--test-threads=<n>`                    | at most `<n>` tests at a time, of all targets with the same `<n>` together             |
  | `--nocapture`, `--show-output`          | print the output of tests that pass, too, when they end                                |

  Any other flag is an evaluation error rather than ignored.
* **`preRun` and `postRun`** run once around the tests of their target, not
  around each test. A target with one of them gets a `cargo nextest run` of its
  own, one after another, before the one for all other targets. So `preRun` can
  export variables for the tests, and `postRun` stop what it started, as with
  libtest. On the other hand, `test.run."*".preRun` takes away the parallelism
  between targets. For a server, prefer a setup hook in `inputs`, such as
  `postgresqlTestHook`: it starts and stops the server once for all tests. A
  [setup script](https://nexte.st/docs/configuration/setup-scripts/) of
  cargo-nextest that leaves a server running in the background can make the
  check hang, as the server keeps the output open.

`CARGO_MANIFEST_DIR`, the `INSTA_*` variables and `CARGO_BIN_EXE_<name>` (when
compiling) are the same. cargo-nextest adds `NEXTEST`, `NEXTEST_BIN_EXE_<name>`
and [others](https://nexte.st/docs/configuration/env-vars/).

## Groups

`checks.testGroups` runs each group of tests in a derivation of its own, with
packages, variables and commands that only this group gets. A
[filterset](https://nexte.st/docs/filtersets/) chooses the tests:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  crates.my_server.checks.testGroups.enable = true;
  crates.my_server.test = {
    engine = "nextest";

    # The tests in tests/api.rs that need a PostgreSQL server.
    groups.db = {
      filter = "binary_id(my_server::api) - test(=env_of_all_tests)";
      inputs = [ pkgs.postgresql pkgs.postgresqlTestHook ];
      env.PGDATABASE = "api_test";
      # When the server is up.
      preRun = "psql -v ON_ERROR_STOP=1 -f tests/fixtures/schema.sql";
    };

    # A single test: its full name and its test executable.
    groups.env.filter = "test(=tests::env_of_all_tests) & binary_id(my_server)";
  };
}
```

The checks are `workspaceMembers.my_server.checks.testGroups.<group>` and
`cargoNix.checks."my_server-test-group-<group>"`: `db`, `env` and **`rest`**,
all tests that no group selects. `rest` is always there, so a new test runs
without being in a group. Here, only `db` starts a server.

| Option in `test.groups.<group>` | Meaning                                                                                                         |
| :------------------------------ | :-------------------------------------------------------------------------------------------------------------- |
| `filter`                        | the tests of the group; `rest` has none                                                                         |
| `inputs`, `env`                 | as in `test.run`, in addition to it; the group's `env` wins                                                     |
| `preRun`, `postRun`             | once around all tests of the group. The tests see what `preRun` exports, unless an `env` sets the same variable |
| `partitions`                    | divides the group into so many derivations, see below                                                           |

* **A group without any test fails**, e.g. after a test was renamed. `rest`
  may be empty. Therefore a group belongs in `crates.<member>`: in
  `localCrates`, it would fail for each member without such tests, so that is
  an evaluation error. Only `rest` can have settings there.
* **A filter that names an unknown target or package**, e.g. `binary(typo)`,
  is an error of cargo-nextest, in the group and in `rest`. Those of all members
  are known.
* **A test may only be in one group.** Otherwise it would run in each of them. With two or
  more groups besides `rest`, the check `testGroupsDisjoint` (in `cargoNix.checks`:
  `"my_server-test-groups-disjoint"`) fails and names the tests and their groups:

  ```text
  crate2nix: error: 1 test of my_server is in several groups of `test.groups` and would run in each of them:

    my_server::api env_of_all_tests: db, env

  Leave each test in one group: subtract one filter from the other, `<filter> - <other filter>`.
  The filters of these groups:

    db: (binary_id(my_server::api))
    env: (test(env_of_all_tests))
  ```

  It is always there, but it is a check of its own: building only
  `my_server-test-group-db` doesn't notice the overlap. It runs no tests: it asks
  cargo-nextest for the tests of each group, with the same test build. It
  lists them without the `env`, `inputs` and `preRun` of the groups, and without
  the `inputs` and `preRun` of `test.run`, so it can miss tests of a harness of your
  own whose list depends on them. Tests that don't run in a group anyway, e.g. the
  ignored ones, don't count.
* `test.run` applies in all groups. Put the `inputs` for a few tests into the
  group rather than into `test.run`: those of `test.run.integration.api` are
  inputs of every group, so each would start the server. Likewise, the `preRun`
  of a target in `test.run` runs in each group, also if the group has none of
  its tests.
* Targets that `test.run` disables run in no group. Targets with
  `engine = "libtest"`, and those with `harness = false`, run in `rest`, once, in
  `rest-1` if it has partitions; no group can select their tests. Targets with a [runner](/crate2nix/37_testing/30_test_binaries/#a-runner-a-test-in-a-nixos-vm)
  stay checks of their own. The doctests are the check `doctests`.
* `profile.<name>.default-filter` in the configuration applies to every group and
  to `rest`: the tests that it leaves out run nowhere, and only the log says so
  (`skipped`).
* Enabling `tests`, too, runs everything twice.

**When it helps**: a group gets a server or a big fixture that others needn't
wait for, groups run on several machines, and Nix keeps the results of the groups
that passed when another one fails. All groups use the same test build, so after a
change to the crate, all of them run again.

### Partitions

`partitions` divides a group among several derivations, e.g. for several
machines. Without other groups, `rest` is all tests:

```nix
{
  localCrates.checks.testGroups.enable = true;
  localCrates.test.engine = "nextest";
  crates.my_server.test.groups.rest.partitions = 4;
}
```

The checks are `rest-1` to `rest-4`. cargo-nextest deals out the tests in turn
(`--partition slice:1/4`), whatever their duration. Each partition gets the
`inputs` and runs `preRun`.

## What is different

* **Targets run at the same time.** With libtest, one test executable
  runs after another. Tests of different targets that use the same port,
  database or file can now get in each other's way. Give these targets
  `flags = [ "--test-threads=1" ]`: with the same number, they share the limit.
  A `test-group` that `overrides` in your configuration give a test replaces this
  limit; limit the tests with `max-threads` of that group then.
* **One process for each test.** What tests share in memory, e.g. a server in a
  `OnceLock`, starts once for each test. Run such a target with libtest:
  `test.run.integration.api.engine = "libtest";`.
* **Doctests** run with rustdoc, as before: cargo-nextest doesn't support them.
* **No tests** are fine, as with libtest: a member or a target without any, or
  whose filters leave none, passes. But `runTests` with `targets` fails if
  those of them that run with cargo-nextest have no test to run.
* **Tests without libtest's harness** (`harness = false`) run [as with
  libtest](/crate2nix/37_testing/20_tests/#tests-without-libtests-harness): the
  program runs once, and its exit code decides. cargo-nextest would first ask it for
  its tests ([`--list --format
  terse`](https://nexte.st/docs/design/custom-test-harnesses/)), which only some
  programs understand, e.g. those with
  [libtest-mimic](https://docs.rs/libtest-mimic). For such a target, set
  `test.run.integration.<target>.engine = "nextest";`. `test.engine`, the `engine` of
  `"*"` and that of `runTests` don't change these targets. Then **listing no tests is
  an error**: a program that doesn't know the arguments would run while
  cargo-nextest lists the tests, and pass without any. Disable the target
  (`enable = false`) where it has no tests, e.g. on another platform.
* **`preRun` can't hide failures** of the targets that cargo-nextest runs. A
  failing test fails the check also after `set +e` or `set +o pipefail` in `preRun`
  or a setup hook, and `exit 0` in `preRun` is an error. This doesn't hold for
  targets with `engine = "libtest"`.
* `testRunner` and `build.override { runTests = true; }` use libtest.
* **Warning in the log**: `failed to detect the rustc libdir` is harmless. It
  only matters for tests that link to the standard library dynamically.
* The JUnit report that `profile.<name>.junit` writes stays in the build
  directory; the output of the check is the log.
