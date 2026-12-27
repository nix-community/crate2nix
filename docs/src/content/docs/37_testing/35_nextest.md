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

`test.engine` chooses **how** tests run, `checks.tests` or
`checks.testTargets` **how they are divided** into derivations; both engines
work with both. The test executables are those of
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
* With `config`, and for a root crate, adding a member, a test
  target or a dependency between members therefore runs the tests of all
  members again.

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
