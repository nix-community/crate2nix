---
title: Examples and benchmarks
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet. This page documents a proposed API for
[#284](https://github.com/nix-community/crate2nix/issues/284) (see also the
stale draft PR [#285](https://github.com/nix-community/crate2nix/pull/285)).
Feedback welcome on the issue.
:::

By default, crate2nix builds the library and the binaries of a crate, like
`cargo build`. Cargo knows more kinds of targets: examples (`examples/`,
`[[example]]`) and benchmarks (`benches/`, `[[bench]]`). Next to `build` and
[`buildTests`](/crate2nix/30_building/40_tests/#building-the-test-binaries-without-running-them),
`rootCrate` and every entry of `workspaceMembers` have attributes for them:

| Attribute       | Cargo equivalent                 | Output                                   |
| :-------------- | :------------------------------- | :--------------------------------------- |
| `build`         | `cargo build`                    | `bin/`, library in the `lib` output      |
| `buildTests`    | `cargo test --no-run`            | `tests/`, `bin/`                         |
| `buildExamples` | `cargo build --examples`         | `examples/`                              |
| `buildBenches`  | `cargo bench --no-run`           | `benches/`                               |

All of them are overridable with the same arguments as `build`
(`features`, `crateOverrides`, ...).

## Building examples

```bash
nix build -f Cargo.nix rootCrate.buildExamples
./result/examples/simple_client
```

In a flake:

```nix
{
  packages.examples = cargoNix.workspaceMembers.my_lib.buildExamples;

  # Make sure the examples keep compiling.
  checks.examples = cargoNix.workspaceMembers.my_lib.buildExamples;
}
```

Examples with `required-features` are only built if those features are
enabled, as with cargo:

```nix
cargoNix.rootCrate.buildExamples.override {
  features = [ "default" "tls" ];
}
```

## Building and running benchmarks

`buildBenches` builds the benchmark executables. Running benchmarks inside a
Nix build rarely gives meaningful numbers, so crate2nix doesn't run them for
you. Run the executables yourself:

```bash
nix build -f Cargo.nix rootCrate.buildBenches
./result/benches/parse --bench
```

Benchmarks with `harness = false`, such as [criterion](https://docs.rs/criterion)
benchmarks, are built as plain executables, those with the default harness with
`rustc --test` like cargo does. Both end up in `benches/`.

To check in CI that the benchmarks still work, run them in test mode, which
executes every benchmark once without measuring:

```nix
pkgs.runCommand "benches-smoke-test" { } ''
  for b in ${cargoNix.rootCrate.buildBenches}/benches/*; do
    "$b" --test
  done
  touch $out
''
```

## Semantics

* Target discovery follows cargo: crate2nix records the examples and benchmarks
  that `cargo metadata` reports (auto-discovered files as well as explicit
  `[[example]]` and `[[bench]]` sections, including `path`, `crate-type` and
  `required-features`) in `Cargo.nix`, like it does for binaries today.
  `autoexamples = false` and `autobenches = false` are honoured.
* Like tests, examples and benchmarks can use the crate's `dev-dependencies`,
  and they link against the crate's own library. They are built with the same
  feature set as the test build, so with
  [`featureUnification = "workspace"`](/crate2nix/30_building/25_feature_unification/)
  they share the dependency builds of all members' tests.
* The library that examples and benchmarks link against is built without
  `--test` and without the dev-dependencies, as with cargo. Building
  `buildExamples` therefore reuses the library of `buildTests`' dependency
  graph instead of rebuilding the library with dev-dependencies.
* Examples with `crate-type = ["cdylib"]` or `["staticlib"]` end up in
  `examples/` as libraries.
* Only the examples and benchmarks of the selected crate are built, not those of
  its dependencies.
* With [profiles](/crate2nix/30_building/60_profiles/), `buildBenches` uses the
  `bench` profile, `buildExamples` the selected profile, as cargo does.
* Cross-compilation: the executables are built for the host platform.
* JSON mode: `lib/build-from-json.nix` gets the same attributes.

## Open questions / alternatives

* PR [#285](https://github.com/nix-community/crate2nix/pull/285) proposed a
  single `buildKinds` list (`[ "lib" "bin" "example" "bench" "test" ]`), passed
  through to a matching `buildRustCrate` argument from
  [NixOS/nixpkgs#221440](https://github.com/NixOS/nixpkgs/pull/221440), and
  replaced `runTests` by a `crateWithTest` function. One attribute per kind, as
  proposed here, keeps `runTests` working, maps one-to-one to cargo commands,
  and gives one derivation per kind, so a failing example doesn't block the
  binary.
* Implementation: `buildRustCrate` in nixpkgs doesn't support examples or
  benchmarks yet. Either the nixpkgs PR gets revived, or crate2nix builds them
  in its own derivation that calls `rustc` with the library from `build`.
* Should `buildExamples` be part of `runTests = true`, like `cargo test` builds
  (but doesn't run) the examples? That would catch broken examples in existing
  checks but makes them slower.
* Should there be `allWorkspaceMembers` counterparts?
