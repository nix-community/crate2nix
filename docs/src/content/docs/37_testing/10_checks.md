---
title: Checks (tests, doctests, clippy, rustfmt and docs)
---

A check is a derivation that looks at one workspace member and either succeeds
or fails the build. crate2nix has nine built-in checks:

| Check         | Like cargo's                                  | Does                                                                                                                        |
| :------------ | :-------------------------------------------- | :-------------------------------------------------------------------------------------------------------------------------- |
| `tests`       | `cargo test --lib --bins --test '*'`          | runs the unit tests of the library and of the binaries, and the integration tests                                           |
| `testTargets` | `cargo test --test <target>`, …               | the same as `tests`, with a derivation for each test target                                                                 |
| `doctests`    | `cargo test --doc`                            | runs the documentation tests of the library                                                                                 |
| `clippy`      | `cargo clippy`                                | lints the library and the binaries                                                                                          |
| `clippyTests` | `cargo clippy --tests`                        | lints the library and the binaries compiled as tests (`#[cfg(test)]`), and the integration tests                            |
| `fmt`         | `cargo fmt --check`                           | checks that the sources of all targets are formatted with rustfmt                                                           |
| `examples`    | `cargo build --examples`                      | builds the examples                                                                                                         |
| `benches`     | `cargo test --bench '*'`                      | builds the benchmarks and runs each once in test mode                                                                       |
| `docs`        | `RUSTDOCFLAGS=-Dwarnings cargo doc --no-deps` | documents the library and the binaries and fails on rustdoc's warnings, see [API docs](/crate2nix/30_building/50_api_docs/) |

You enable them in a
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/) module. No
check is enabled [by default](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig).
The recommended `baseConfig = "0.16"` enables `tests` for all workspace members.

You can add [your own checks](#your-own-checks) to them, e.g. to [run the tests
with cargo-nextest](#example-running-the-tests-with-cargo-nextest).

## What checks have in common

* Every check is a derivation of its own and never part of `build`: a failing
  test or lint doesn't keep you from building the crate.
* Checks only check the selected member, not its dependencies, which are built
  normally and shared with the regular build (`clippy`) or the test build (the
  other checks).
* Checks exist for workspace members only. Enabling one for another crate by its
  name (`crates.<name>`) is an error, and enabling one in `dependencyCrates` has
  no effect, with a warning, see [Validation and
  warnings](/crate2nix/90_reference/40_crate2nix_config_semantics/#validation-and-warnings).
* They are built with the settings of the `Cargo.nix`: its `rootFeatures`,
  profiles and `crate2nixConfig`. Unlike `build`, they have no
  `.override { features = …; }`.

## Selecting checks

`checks.<name>.enable` enables a check, for all members in `localCrates` or for
one in `crates.<name>`:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    crate2nixConfig = { lib, ... }: {
      # crate2nix's `buildRustCrate`, needed for `doctests`, `clippy` and
      # `clippyTests`. The base config "0.16" sets it for a Cargo.nix
      # generated with `--no-embed-lib`.
      buildRustCrateForPkgs = crate2nix.tools.${system}.buildRustCrateForPkgs;
      localCrates.checks = {
        tests.enable = true;
        doctests.enable = true;
        # `mkDefault`, so that a single crate can disable it.
        clippy.enable = lib.mkDefault true;
        clippy.tests = true; # the `clippyTests` check
      };
      crates.my_bindings.checks.clippy.enable = false;
    };
  };
in
{
  # { my_server-tests = …; my_server-doctests = …; my_server-clippy = …; … }
  checks = cargoNix.checks;
}
```

The [option reference](/crate2nix/90_reference/30_options/#checks) describes these options in detail.

| Option                      | Type            | Default                                                               | Meaning                                                                        |
| :-------------------------- | :-------------- | :-------------------------------------------------------------------- | :----------------------------------------------------------------------------- |
| `checks.tests.enable`       | `null` or bool  | `null` (disabled; `true` for local crates with `baseConfig = "0.16"`) | whether the member has the `tests` check                                       |
| `checks.testTargets.enable` | `null` or bool  | `null` (disabled)                                                     | whether the member has the `testTargets` checks                                |
| `checks.doctests.enable`    | `null` or bool  | `null` (disabled)                                                     | whether the member has the `doctests` check                                    |
| `checks.clippy.enable`      | `null` or bool  | `null` (disabled)                                                     | whether the member has the `clippy` check                                      |
| `checks.clippy.tests`       | bool            | `false`                                                               | with `clippy.enable`, whether the member also has the `clippyTests` check      |
| `checks.clippy.args`        | list of strings | `[ "-Dwarnings" ]`                                                    | arguments for `clippy-driver`; definitions replace the default and concatenate |
| `checks.fmt.enable`         | `null` or bool  | `null` (disabled)                                                     | whether the member has the `fmt` check                                         |
| `checks.examples.enable`    | `null` or bool  | `null` (disabled)                                                     | whether the member has the `examples` check                                    |
| `checks.benches.enable`     | `null` or bool  | `null` (disabled)                                                     | whether the member has the `benches` check                                     |

The enabled checks are available as

* `workspaceMembers.<member>.checks.<check>` and, if there is a `rootCrate`,
  `rootCrate.checks.<check>`,
* `cargoNix.checks."<member>-<check>"`: those of all members, e.g. for a flake's
  `checks`,
* `cargoNix.allWorkspaceMembersChecks.checks."<member>-<check>"`: the same
  derivations, evaluated together. That is faster if you need all of them, except
  with `featureUnification = "workspace"` (as in the base config `"0.16"`), where
  `cargoNix.checks` is as fast, see
  [Checking all workspace members](/crate2nix/30_building/10_building_binaries/#checking-all-workspace-members).

In a flake with the `checks` above for each system:

```bash
nix build .#checks.x86_64-linux.my_server-clippy
```

`nix build -f Cargo.nix workspaceMembers.my_server.checks.clippy` works, too, if
`crate2nix-config.nix` next to `Cargo.nix` enables the check and sets
`buildRustCrateForPkgs`.

The [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts)
adds them to the flake's `checks` with `crate2nix.checks.enable = true`.

## Tests and doctests

`tests` runs all test executables of the member in one derivation, whose output
is the log. `doctests` does the same for the documentation tests; for a member
without doctests, it succeeds. If both are enabled, they share one test build.

The tests run in a writable copy of the crate's source, the doctests in a
read-only one. Both run in the `checkPhase` with `runHook preCheck` and `runHook
postCheck`, so that setup hooks such as `postgresqlTestHook` work. `test.run` of
`crate2nixConfig` sets the environment variables, packages, flags and hooks of the
tests, or disables single test targets, see [Rust
tests](/crate2nix/37_testing/20_tests/#choosing-which-tests-run).

### One derivation per test target

With `checks.testTargets.enable`, each test target of the member runs in a
derivation of its own, e.g. so that the targets run in parallel, or one that
failed runs again without the others:

```nix
{
  localCrates.checks = {
    tests.enable = false;
    testTargets.enable = true;
  };
}
```

They are `workspaceMembers.<member>.checks.testTargets.<kind>.<target>`, with
the kinds of `test.run` (`lib`, `bins`, `integration`) and the names of
[`tests.json`](/crate2nix/37_testing/30_test_binaries/#the-test-targets-file-testsjson),
which `test.run.<kind>.<target>` uses, too: the library's name with `_` for `-`,
the binaries' names, and the integration tests named after their files
(`tests/api.rs` and `tests/api/main.rs` are `api`): like `tests`, crate2nix
builds all of these files, whatever `Cargo.toml` says about them. In `cargoNix.checks`, they
are `"<member>-test-<kind>-<target>"`, e.g. `my_server-test-integration-api`.

* They are the test targets that `tests` runs: those that the test build has
  and `test.run` doesn't disable. Binaries whose `required-features` aren't
  enabled have none. A source filter that leaves out files of the test targets
  that `Cargo.nix` records makes their derivations fail.
* They run with the same test build as `tests` and the same settings of
  `test.run`, so enabling both compiles the tests once but runs them twice;
  usually you disable `tests`.
* The doctests are a check of their own, `doctests`, already.
* The names are those of crate2nix's `buildRustCrate` and of a recent nixpkgs;
  an older one names `tests/api/main.rs` `api_main`, so that its derivation
  fails.
* A target with a [runner](/crate2nix/37_testing/30_test_binaries/#a-runner-a-test-in-a-nixos-vm)
  of its own runs with it, also without `testTargets`.
* They need a `Cargo.nix` generated by crate2nix 0.16.0 or later, which
  records whether a member has a library and the files in its `tests/`. Like `tests`, they don't exist if the build
  platform can't run the member's test executables.

See [Rust tests](/crate2nix/37_testing/20_tests/) for `test.run` and `test.build`,
and [Test binaries and runners](/crate2nix/37_testing/30_test_binaries/) for the test
builds and `runTests`.

## Clippy

`clippy` compiles the member's library and binaries with `clippy-driver`, against
the same dependencies and with the same profile as `build`. Unlike `cargo clippy`,
which uses the `dev` profile, it thus doesn't see code under
`#[cfg(debug_assertions)]` in a `release` build. It only checks the crate, without
generating code.

* **Arguments**: [`checks.clippy.args`](/crate2nix/90_reference/30_options/#checksclippyargs)
  come after the crate's other flags, so they
  override them. With the default, `-Dwarnings`, every warning fails the check.
  To keep it when you add arguments, repeat it:

  ```nix
  {
    localCrates.checks.clippy.args = [ "-Dwarnings" "-Wclippy::pedantic" ];
  }
  ```

* **`[lints]` of `Cargo.toml`** only apply with `lints = "cargo"`, e.g.
  `localCrates.lints = "cargo"`, which the base config `"0.16"` sets. This is an
  option of the crate, so `build` gets them, too.
* **`capLints`** of the crate doesn't apply to the check: lints are never capped.
* **`clippy.toml`** is found in the crate's own directory. A member's source
  doesn't include the files of the workspace root, so a `clippy.toml` there only
  applies to a root crate. For the members, set the environment variable
  `CLIPPY_CONF_DIR` to a directory with the file, e.g.
  `localCrates.env.CLIPPY_CONF_DIR = ./clippy;`. `build` gets the variable, too.
* **Build scripts** are compiled with `rustc` and not linted, unlike with
  `cargo clippy`.
* **Hooks**: `preConfigure`, `postConfigure` and `preBuild` of the crate run. The
  hooks after compilation (`postBuild`, `preInstall`, `postInstall`, `preFixup`,
  `postFixup`) don't, as there are no libraries or executables for them.

`clippyTests` does the same for the test targets, with the dev-dependencies and
the settings of the test build (e.g. `test.build` and the test profile). Lints in
code under `#[cfg(test)]` or in `tests/` only fail `clippyTests`, not `clippy`.
Both together cover the targets of `cargo clippy --all-targets` except for build
scripts, examples and benchmarks, which they don't lint.

## Rustfmt

`fmt` runs `rustfmt --check` on the root files of all targets of the member, as
`cargo metadata` lists them when `crate2nix generate` runs: the library, the
binaries, the build script, the integration tests (also those with
`test = false`), the examples and the benchmarks. rustfmt follows the modules
that they declare, so it checks the files that `cargo fmt --check -p <member>`
checks. A file that isn't formatted fails the check with rustfmt's diff:

```nix
{
  localCrates.checks.fmt.enable = true;
}
```

* **The source** is that of the member's `build`, e.g. with
  [source filtering](/crate2nix/32_configuring/50_source_filtering/) or a `src` of
  crate2nixConfig.
* **`rustfmt.toml`** (or `.rustfmt.toml`) is found as by `cargo fmt`: in the
  directories of the files and above them. A member's source usually doesn't
  include the directories above it, so crate2nix looks for the file from the
  member's directory up to that of `Cargo.nix`, and passes the first one it
  finds with `--config-path`, unless the member's directory has its own. Not
  above the directory of `Cargo.nix`, and only if the local crates' source is a
  path, as by default; otherwise, put the file into the member's directory.
* **rustfmt** comes from the [`toolchain`](/crate2nix/35_toolchains/10_choosing_a_toolchain/)
  of crate2nixConfig, if set; it needs the `rustfmt` component. Otherwise it is
  `pkgs.rustfmt`, also if `buildRustCrateForPkgs` uses another toolchain. Set
  `toolchain` if your formatting depends on the version of rustfmt.
* The check doesn't compile anything and works with any `buildRustCrate`. It
  needs a `Cargo.nix` generated by crate2nix 0.16.0 or later, which records the
  root files (`sourceRoots`).
* Unlike `cargo fmt`, it doesn't need the workspace's `Cargo.toml`, and it uses
  the edition of the crate for all its targets. A target whose file isn't in the
  source, e.g. because a source filter leaves out `tests/`, isn't checked, with
  a message in the log.

## Examples and benchmarks

`examples` builds the examples of the member: it is the member's
`examplesBuild`. `benches` builds the benchmarks (`benchesBuild`) and runs each
once, without measuring, with the settings of `bench.run`. Neither is part of
`tests` or of a base config. See [Examples and
benchmarks](/crate2nix/37_testing/40_examples_and_benches/).

## Semantics

* `doctests`, `clippy`, `clippyTests`, `examples`, `benches` and `docs` need [crate2nix's
  `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/), as in the
  example above. With nixpkgs' one, evaluating them is an error that says how to
  switch. `tests` works with both.
* clippy must come from the same toolchain as `rustc`. The default is
  `pkgs.clippy`; for a
  [custom toolchain](/crate2nix/35_toolchains/20_custom_toolchains/), override it
  together with `rustc` and `cargo`, e.g. with a [Rust
  overlay](/crate2nix/35_toolchains/30_using_a_rust_overlay/):

  ```nix
  buildRustCrateForPkgs = pkgs:
    let
      toolchain = pkgs.pkgsBuildHost.rust-bin.stable.latest.default;
    in
    (crate2nix.lib.buildRustCrateForPkgs pkgs).override {
      rustc = toolchain;
      cargo = toolchain;
      clippy = toolchain;
    };
  ```

* Cross-compilation: `tests`, `doctests` and `benches` don't exist if the build platform
  can't run executables of the host platform, except those of proc-macros, which
  are [built for the build
  platform](/crate2nix/32_configuring/40_build_platform_crates/#proc-macro-workspace-members).
  The clippy, `fmt`, `examples` and `docs` checks always exist.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) has no checks. It accepts these options but
  ignores them, with a warning. It has `examplesBuild` and `benchesBuild`.

## Your own checks

`mkCheck`, an argument of `crate2nixConfig` modules, makes a check from a script.
Give it a name in `checks` and enable it, like a built-in check:

```nix
{ mkCheck, ... }:
{
  crates.my_cli.checks.help = {
    enable = true;
    check = mkCheck {
      # Runs the executable of the crate.
      script = { build, ... }: ''
        ${build}/bin/my-cli --help
      '';
    };
  };
}
```

This is `workspaceMembers.my_cli.checks.help`, and `my_cli-help` in
`cargoNix.checks`. In `localCrates.checks.<name>`, all members of the workspace
get the check. `enable` and `check` merge across the layers like the other
options, so `crates.<name>.checks.help.enable = false` disables it for one crate if
`localCrates` uses `lib.mkDefault true`.

`mkCheck` takes

* `script`: a function from the **context** to shell commands. A command that
  fails (also in a pipe) fails the check.
* `inputs`: packages for the `PATH`: a list, or a function from the context to
  one. Their setup hooks run, so `postgresqlTestHook` works as in the
  [tests](/crate2nix/37_testing/20_tests/#a-test-that-needs-a-database).
* `env`: environment variables, which these hooks see, too: an attribute set, or a
  function from the context to one.

The context has these attributes. Take it as `{ build, ... }:`, as it may get
more:

| Attribute      | Content                                                                                                                                                                |
| :------------- | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `crate`        | `{ crateName, version, edition, features, packageId, relativePath }`; `features` are those of the test build                                                           |
| `src`          | the source that the tests are compiled from                                                                                                                            |
| `build`        | the crate's normal build                                                                                                                                               |
| `testBinaries` | the test build of the `tests` check, with the test executables in `tests/` and [`tests.json`](/crate2nix/37_testing/30_test_binaries/#the-test-targets-file-testsjson) |
| `binaries`     | a build with the crate's executables in `bin/`, for the tests: `testBinaries`, or `build` with a `buildRustCrate` whose test build has none                            |
| `testRun`      | the crate's settings of `test.run`: `{ "*" = { inputs, env, … }; lib = { … }; … }`; they only apply if the script (or `inputs`, `env`) uses them                       |
| `pkgs`         | the package set that the crate is built for                                                                                                                            |

* Only what the script refers to is built: a check that only looks at the source
  doesn't wait for the crate.
* The script runs in a writable copy of `src`. What it prints is the check's
  output, unless it creates `$out` itself, e.g. as a directory with reports. A check
  that fails has no output, only the log of the build.
* The checks don't exist if the build platform can't run the crate's executables
  (cross-compilation), like `tests`.
* A name in `checks` that isn't built in and has no `check` is an error, e.g. a
  typo. Your names can't be those of built-in checks.

You don't need this for a derivation that only belongs to one crate: it can use
`workspaceMembers.<member>.build` or
[`testBuildOnly`](/crate2nix/37_testing/30_test_binaries/) directly. To run
selected tests in a derivation of their own, use
[`runTests`](/crate2nix/37_testing/30_test_binaries/#running-selected-tests-runtests).

### Example: running the tests with cargo-nextest

[cargo-nextest](https://nexte.st) runs each test in a process of its own, can
select tests with [filtersets](https://nexte.st/docs/filtersets/), retries flaky
tests and writes JUnit reports. It can run the test executables that crate2nix has
built, without cargo, if it gets the metadata that it would ask cargo for.
[`nextest.nix`](https://github.com/nix-community/crate2nix/blob/master/sample_projects/nextest/nextest.nix)
in crate2nix's sample projects does that with `mkCheck`. The metadata formats belong
to nextest and may change with it, so copy the file into your project:

```nix
# crate2nix-config.nix
{ lib, pkgs, mkCheck, ... }:
let
  nextest = import ./nextest.nix { inherit lib mkCheck; };
in
{
  # Two derivations: the tests in tests/db.rs, with a PostgreSQL server, and
  # all other ones, without it.
  crates.my_server.checks = nextest.groupChecks {
    db = {
      filter = "binary(db)";
      inputs = [ pkgs.postgresql pkgs.postgresqlTestHook ];
      env.PGDATABASE = "my_server";
    };
  };
}
```

These are the checks `nextest-db` and `nextest-rest`. The latter runs all tests that
no group selects, so that no test is left out. `nextest.nix` has

* `check { filter; config; flags; inputs; env; preRun; postRun; }`: one check,
  `config` being the content of nextest's configuration file,
* `groupChecks`, as above,
* `partitionChecks <count> { … }`: the tests split into `count` checks,
* `metadata` and `archive`: the metadata, and the tests packed like `cargo nextest
  archive` does, e.g. to run them in a NixOS VM.

To keep in mind:

* **Caching**: all of these checks depend on the same test build. After a change of the
  crate all of them run again. Splitting only helps to run them in parallel, with
  different inputs, or again after a failure.
* **Doctests** don't run with nextest: enable `doctests`, too, and disable `tests`,
  which would run the other tests twice.
* **`test.run`**: only the `inputs` and `env` of `test.run."*"` apply. nextest runs
  single tests, not test executables, so the settings of targets, `enable`,
  `flags`, `preRun`, `postRun` and `runner` have no effect.
* **No tests**: a filter that selects no test fails the check. For members that
  have none, use `flags = [ "--no-tests=pass" ]`. A filter with a `binary(…)` or
  `package(…)` that the member doesn't have is an error even then, so set such
  filters for single members, not in `localCrates`.
* **Shared state**: tests in different processes don't share a `static`, e.g. a server
  that the first test starts. They do share the server of a setup hook.

## Workspace-wide checks

Some checks are about the whole workspace, not single crates, e.g.
`cargo deny` or `cargo audit` on `Cargo.lock`. They don't need crate2nix and are
simplest as plain flake checks:

```nix
checks.deny = pkgs.runCommand "cargo-deny-check" {
  nativeBuildInputs = [ pkgs.cargo-deny ];
} ''
  cd ${./.}
  cargo deny --offline check licenses
  touch $out
'';
```

## Not implemented yet

These parts of the design don't exist yet.

* **The toolchain** (`rustc`, `cargo`, …) in the context of your own checks. Until
  then, add yours to `inputs`.
* **A compiler wrapper** for your own checks (`rustcWrapper` instead of `script`),
  to compile the crate once more like `clippy` does.
