---
title: Rust tests
sidebar:
  badge: { text: 'Experimental', variant: 'caution' }
---

:::tip[Not thaaat experimental]

Running tests has been supported by `crate2nix` for a while now but is still
marked as experimental. Don't let that scare you too much: we intend to support
tests in the future but the interface might slightly change.

:::

## Running rust tests

There is some experimental support for running tests of your rust crates. All of
the crates in the workspace will have their tests executed. When enabling test
execution (`runTests = true;`), failing tests will make the whole build fail
unless you explicitly disable this via test hooks: see the section below. To
run only some kinds of tests, e.g. only the unit tests, pass a list instead, see
[Choosing which tests run](#choosing-which-tests-run).

```nix
      let cargo_nix = callPackage ./Cargo.nix {};
          crate2nix = cargo_nix.rootCrate.build.override {
     runTests = true;
     testInputs = [ pkgs.cowsay ];
   };
      in ...
```

`testInputs` is optional and allows passing inputs to the test execution that
should be in scope. Defaults to an empty list and is ignored when `runTests`
equals `false`.

## Custom pre/post test hooks

Want to customize your test execution? Use the `testPreRun` and `testPostRun`
crate attributes(next to `runTests` in the example above). `crate2nix` executes
the bash snippets in `testPreRun` and `testPostRun` directly before and after
the actual test command, and in the same shell. Some example use-cases include:

* Setting some environment variable that is needed for the test.

* Setting (and then unsetting) the bash `set +e` option to not fail the
  derivation build even if a test fails. This is quite useful if your tests are
  not flaky and you want to cache failures.

## Choosing which tests run

`runTests` also takes a list of the kinds of tests to run. The kinds are named
after cargo's target selection flags:

| Kind      | Like cargo's | Runs                                          |
| :-------- | :----------- | :-------------------------------------------- |
| `"lib"`   | `--lib`      | the unit tests of the library                 |
| `"bins"`  | `--bins`     | the unit tests of every binary                |
| `"tests"` | `--test '*'` | the integration tests (the files in `tests/`) |

```nix
# As before: unit and integration tests, i.e. [ "lib" "bins" "tests" ].
cargoNix.rootCrate.build.override { runTests = true; }

# Only the unit tests, e.g. when the integration tests need a database and
# run elsewhere.
cargoNix.rootCrate.build.override { runTests = [ "lib" "bins" ]; }

# Only the integration tests.
cargoNix.rootCrate.build.override { runTests = [ "tests" ]; }
```

`runTests = true` keeps its meaning, `[ "lib" "bins" "tests" ]`.
`runTests = false` and `runTests = [ ]` run no tests. Any other kind is an
evaluation error. Doctests (cargo's `--doc`) are not supported yet, see
[#144](https://github.com/nix-community/crate2nix/issues/144): `"doc"` is an
evaluation error for now.

A kind without targets is not an error: `[ "lib" ]` on a crate without a
library runs nothing.

* `testInputs`, `testPreRun` and `testPostRun` apply to all selected kinds, and
  `testCrateFlags` are passed to every test executable that runs, so filters
  such as `[ "--skip" "slow" ]` apply to all of them.
* The test build always builds all test executables, whatever `runTests`
  selects, so that it can be shared between checks that run different kinds.
* When cross-compiling, tests are skipped if the build platform can't execute
  binaries of the host platform.
* The JSON output (`lib/build-from-json.nix`) doesn't support `runTests`.

### The test targets file: `tests.json`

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
`runTests` uses `tests.json` to pick the executables to run. The test build is
not exposed as an attribute of `Cargo.nix` yet, so for now `tests.json` is
mainly of interest when you look at the build in the Nix store.

crate2nix knows the library and binary targets from `Cargo.toml` and the
build; every other executable is an integration test. If an integration test
has the same name as a binary, e.g. `src/main.rs` of crate `foo` and
`tests/foo.rs` (or `tests/foo/main.rs`), the test build fails with an error
that names the binary, since `buildRustCrate` builds both test executables to
the same file. Names that only differ in `-` and `_` collide as well. Rename
the integration test to fix that.
