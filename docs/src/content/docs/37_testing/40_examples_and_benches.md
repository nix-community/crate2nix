---
title: Examples and benchmarks
description: Build the examples and benchmarks of workspace members, and check that they keep compiling and running.
---

By default, crate2nix builds the library and the binaries of a crate, like
`cargo build`. Cargo knows more kinds of targets: examples (`examples/`,
`[[example]]`) and benchmarks (`benches/`, `[[bench]]`). As with the tests,
crate2nix builds them in derivations of their own, next to `build`, and you
configure them in [`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/),
not with `.override`:

| Attribute of a member | Like cargo's                       | Output                                                                 |
| :-------------------- | :--------------------------------- | :--------------------------------------------------------------------- |
| `build`               | `cargo build`                      | the library, in `lib`, and `bin/`                                      |
| `testBuildOnly`       | `cargo test --no-run`              | `tests/`, see [Test binaries](/crate2nix/37_testing/30_test_binaries/) |
| `examplesBuild`       | `cargo build --examples`           | `examples/`                                                            |
| `benchesBuild`        | `cargo bench --no-run --bench '*'` | `benches/`                                                             |

`rootCrate` and every entry of `workspaceMembers` have them. They are separate
from `build`, so `build` doesn't change and a broken example never blocks the
package. (`nix-build -A rootCrate` builds all derivations of the attribute set,
these too, like `testBuildOnly`: build `rootCrate.build` for the package
alone.) Two
[checks](/crate2nix/37_testing/10_checks/) make sure that they keep working:

| Check      | Like cargo's             | Does                                                  |
| :--------- | :----------------------- | :---------------------------------------------------- |
| `examples` | `cargo build --examples` | builds the examples of the member                     |
| `benches`  | `cargo test --bench '*'` | builds the benchmarks and runs each once in test mode |

## Building examples

```bash
nix build -f Cargo.nix rootCrate.examplesBuild
./result/examples/simple_client
```

Both need [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/),
which the base config `"0.16"` sets for a `Cargo.nix` generated with
`--no-embed-lib`; otherwise pass it as `buildRustCrateForPkgs`.

In a flake, with the checks enabled in `crate2nix-config.nix`:

```nix
# crate2nix-config.nix
{ lib, ... }:
{
  baseConfig = "0.16";
  # Make sure the examples keep compiling, without blocking the package.
  localCrates.checks.examples.enable = lib.mkDefault true;
}
```

```nix
let
  my_lib = cargoNix.workspaceMembers.my_lib;
in
{
  packages.default = my_lib.build;
  packages.examples = my_lib.examplesBuild;
  checks = cargoNix.checks; # { my_lib-examples = …; … }
}
```

Examples with `required-features` are only built if those features are
enabled, as with cargo. The features are those of the `Cargo.nix`, so enable
them for the whole build:

```nix
# crate2nix-config.nix
{
  rootFeatures = [ "default" "tls" ];
}
```

An example that doesn't build, or needs more than the others, is configured on
its own, by the name of its target:

```nix
{ pkgs, ... }:
{
  # Not built, neither by `examplesBuild` nor by the check.
  crates.my_lib.example.targets.gui_demo.enable = false;
  # Only for compiling the examples, never for `build`.
  crates.my_lib.example.build.buildInputs = [ pkgs.openssl ];
}
```

## Building and running benchmarks

`benchesBuild` builds the benchmark executables. Running benchmarks inside a
Nix build rarely gives meaningful numbers, so crate2nix doesn't measure them
for you. Run the executables yourself:

```bash
nix build -f Cargo.nix rootCrate.benchesBuild
./result/benches/parse --bench
```

Benchmarks with `harness = false`, such as [criterion](https://docs.rs/criterion)
benchmarks, are built as plain executables, those with the default harness with
`rustc --test` like cargo does. Both end up in `benches/`. Like
examples in `examples/`, they are named after their targets, without a hash
(target names are unique within a kind).

The `benches` check runs every benchmark once, like `cargo test --bench '*'`:
without arguments, so that libtest and criterion run each benchmark once in
test mode, without measuring:

```nix
# crate2nix-config.nix
{
  crates.my_lib.checks.benches.enable = true;
  # Like test.run: environment, packages and flags of the run, per target.
  crates.my_lib.bench.run.parse = {
    env.PARSE_FIXTURES = "fixtures";
    flags = [ "--skip" "huge_input" ];
  };
}
```

## Options

| Option                              | Type           | Default           | Meaning                                                                                        |
| :---------------------------------- | :------------- | :---------------- | :--------------------------------------------------------------------------------------------- |
| `checks.examples.enable`            | `null` or bool | `null` (disabled) | whether the member has the `examples` check                                                    |
| `checks.benches.enable`             | `null` or bool | `null` (disabled) | whether the member has the `benches` check                                                     |
| `example.build`                     | settings       | `{ }`             | settings of a layer (`buildInputs`, `env`, …) only for compiling the member's examples         |
| `bench.build`                       | settings       | `{ }`             | the same, only for compiling the member's benchmarks                                           |
| `example.targets.<name>.enable`     | bool           | `true`            | whether the example is built                                                                   |
| `bench.targets.<name>.enable`       | bool           | `true`            | whether the benchmark is built (and so run by the check)                                       |
| `bench.run.<name>`, `bench.run."*"` | run options    | as in `test.run`  | `env`, `flags`, `inputs`, `preRun`, `postRun` of the `benches` check, per benchmark or for all |

Like the other checks, `examples` and `benches` exist for workspace members
only, are derivations of their own, and are in
`workspaceMembers.<member>.checks.<check>` and `cargoNix.checks."<member>-<check>"`.
The [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts) adds
them with `crate2nix.checks.enable = true`. With `crate2nix.packages.enable =
true`, it also adds the packages `"<member>-examples"` (`examplesBuild`) for
each member that has examples and `"<member>-benches"` (`benchesBuild`) for
each member that has benchmarks, if the crates are built with crate2nix's
`buildRustCrate`: members without any get none, so that `nix flake show`
doesn't list empty packages, and with nixpkgs' `buildRustCrate`, which can't
build them, there are none, so that the flake's packages still evaluate.
Enabling the checks for all members is
`localCrates.checks.examples.enable = true;` and
`localCrates.checks.benches.enable = true;`.

The options are singular like `test.build` and `test.run` (and cargo's
`[[example]]` and `[[bench]]`); the checks are plural like `tests`.
`example.build` and `bench.build` only apply to the member's own examples and
benchmarks, not to its dependencies; in `localCrates` they apply to each
member, in `dependencyCrates` they have no effect, with a warning, as checks
there. `bench.run` has no `enable` and no `runner`: to leave a benchmark out,
use `bench.targets.<name>.enable = false`.

## Semantics

* Target discovery follows cargo: crate2nix records the examples and benchmarks
  that `cargo metadata` reports (auto-discovered files as well as explicit
  `[[example]]` and `[[bench]]` sections, including `path`, `crate-type` and
  `required-features`) in `Cargo.nix`, like it does for binaries today.
  `autoexamples = false` and `autobenches = false` are honoured. A `Cargo.nix`
  generated by a crate2nix before 0.16.0 has none: `examplesBuild` and
  `benchesBuild` build an empty output and the checks succeed, with a warning
  to regenerate it.
* A member without examples or benchmarks gets an empty `examples/` or
  `benches/`; its checks succeed. A name in `example.targets`,
  `bench.targets` or `bench.run` that the crate doesn't have is an error.
* Like tests, examples and benchmarks can use the crate's `dev-dependencies`,
  and they link against the crate's own library, which is built without
  `--test`, as with cargo. As with `testBuildOnly`, the library is compiled
  again in the derivation of `examplesBuild` or `benchesBuild`, next to the
  examples or benchmarks.
* Features: as with cargo, the features that the dev-dependencies enable are
  unified in (the feature set of the test build). Where that is the same as
  `build`'s, `examplesBuild` reuses `build`'s dependencies (the same
  derivations); where it isn't, it builds them again with these features, as
  cargo does.
* [Profiles](/crate2nix/32_configuring/60_profiles/): `examplesBuild` uses the
  profile of `build`, `benchesBuild` the `bench` profile, as cargo does, or
  the one that
  [`benchCargoProfile`](/crate2nix/32_configuring/60_profiles/#the-profile-of-the-benchmarks)
  chooses. Like `testCargoProfile`, it applies the profiles to the benchmarks
  even if they don't apply to `build`. So `benchesBuild` shares the
  dependencies with `build` only if both profiles compile them the same way
  (e.g. with `benchCargoProfile = null`), and neither shares them with the
  test builds, which use `testCargoProfile`. The benchmarks always unwind, as
  with cargo.
* `test.build` doesn't apply to examples and benchmarks; `example.build` and
  `bench.build` do.
* Examples with `crate-type = ["cdylib"]` or `["staticlib"]` end up in
  `examples/` as libraries (e.g. `libplugin.so`).
* Benchmarks and examples whose `required-features` aren't all enabled are
  left out, with a message in the build log; the `benches` check doesn't run
  them.
* Only the examples and benchmarks of workspace members are built, not those of
  their dependencies.
* Cross-compilation: the executables are built for the host platform, those
  of a proc-macro member for the build platform, like its tests. The
  `benches` check doesn't exist if the build platform can't run them, like
  `tests`; `examples` always exists.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) has `examplesBuild` and `benchesBuild` too, but no
  checks: it accepts the options of the checks and `bench.run` and ignores
  them, with a warning.
* Not supported yet: `CARGO_BIN_EXE_<name>` in benchmarks (cargo sets it, as
  for integration tests: `benchesBuild` doesn't build the binaries), and the
  link arguments of build scripts for examples and benchmarks
  (`cargo:rustc-link-arg-examples`, `-benches`); examples get those of the
  binaries (`cargo:rustc-link-arg-bins`).

## Design decisions

* Implementation: `buildRustCrate` in nixpkgs doesn't support examples or
  benchmarks. [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/)
  has a patch that adds a `buildTargets` argument (`[ "examples" ]`,
  `[ "benches" ]`, optionally with `"bins"`), similar to `buildKinds` in
  [NixOS/nixpkgs#221440](https://github.com/NixOS/nixpkgs/pull/221440), and
  that is upstreamable. With nixpkgs' `buildRustCrate`, evaluating
  `examplesBuild`, `benchesBuild` or their checks is an error that explains how
  to switch, as for `doctests`.
* An earlier draft selected the targets with
  `build.override { buildTargets = [ "lib" "bins" "examples" ]; }`. Separate
  attributes and checks follow `testBuildOnly` and the other checks instead:
  `build` stays the release build, the settings live in one place
  (crate2nixConfig) and are shared by every import of the `Cargo.nix`, and
  nothing re-instantiates the member.
* The `tests` check doesn't build the examples, unlike `cargo test`, and no
  base config enables the `examples` check: it is opt-in, so that existing
  checks don't get slower and a broken example doesn't fail them.
* `test.build` doesn't apply to examples and benchmarks, only `example.build`
  and `bench.build` do, so that `test.build` never changes `examplesBuild`.
* The benchmarks are built with cargo's `bench` profile by default, as by
  `cargo bench`, see [`benchCargoProfile`](/crate2nix/32_configuring/60_profiles/#the-profile-of-the-benchmarks).
* The flake-parts module adds `"<member>-examples"` and `"<member>-benches"`
  packages only for members that have examples or benchmarks, see
  [Options](#options).
