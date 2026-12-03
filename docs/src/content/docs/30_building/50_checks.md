---
title: Checks (clippy, rustfmt, nextest)
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet. This page documents the APIs of the open PRs
[#445](https://github.com/nix-community/crate2nix/pull/445) (clippy, for
[#195](https://github.com/nix-community/crate2nix/issues/195)) and
[#462](https://github.com/nix-community/crate2nix/pull/462) (cargo-nextest),
and a proposed API for
[#449](https://github.com/nix-community/crate2nix/issues/449) (rustfmt).
Feedback welcome on the issues and PRs.
:::

Like [`runTests`](/crate2nix/30_building/40_tests/), these checks are
arguments of `build.override` on `rootCrate` or a `workspaceMembers` entry.
They only check the selected crate, not its dependencies, which are built
normally and shared with the regular build.

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix { };
  member = cargoNix.workspaceMembers.my_server.build;
in
{
  checks = {
    my_server-tests = member.override { runTests = true; };
    my_server-clippy = member.override { runClippy = true; };
    my_server-fmt = member.override { runRustfmt = true; };
  };
}
```

## Clippy

```nix
cargoNix.rootCrate.build.override {
  runClippy = true;
  clippyArgs = [ "-Dwarnings" "-Wclippy::pedantic" ];
}
```

* With `runClippy = true`, the crate's targets (library, binaries and, if
  `runTests` is set, the test targets) are compiled with `clippy-driver`
  instead of `rustc`. Lints that fire are printed in the build log. Build
  scripts are compiled with `rustc`, as with `cargo clippy`.
* `clippyArgs` are passed to `clippy-driver`. The default is `[ "-Dwarnings" ]`,
  so any warning fails the build, which is what you usually want in CI.
  Use `[ ]` to only print the lints.
* The result is the normal build output: a crate that passes clippy is also
  the crate you deploy, so a check doesn't build the crate a second time
  unless you build both the checked and the unchecked variant.
* Clippy needs `clippy-driver` from the same toolchain as `rustc`. With
  nixpkgs' toolchain, crate2nix uses `pkgs.clippy`. For a
  [custom toolchain](/crate2nix/35_toolchains/10_custom_toolchains/), pass it
  to `buildRustCrate`:

  ```nix
  pkgs.callPackage ./Cargo.nix {
    buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate.override {
      rustc = toolchain;
      cargo = toolchain;
      clippy = toolchain; # must contain bin/clippy-driver
    };
  }
  ```

* Lint levels from the crate's `[lints]` table (and `[workspace.lints]`) in
  `Cargo.toml` apply, as with `cargo clippy`. For this, crate2nix records the
  table in `Cargo.nix` and passes it to `buildRustCrate`'s `lints` argument;
  `clippyArgs` come after it and win.
* Cross-compilation works: clippy is a compiler, so it runs on the build
  platform for the host platform.
* JSON mode: `lib/build-from-json.nix` gets the same arguments.

## rustfmt

```nix
cargoNix.rootCrate.build.override {
  runRustfmt = true;
}
```

* With `runRustfmt = true`, crate2nix runs `rustfmt --check` on all Rust files
  of the crate's targets (library, binaries, tests, examples, benchmarks and
  `build.rs`) and fails the build if any of them isn't formatted. The diff is
  printed in the build log.
* The edition is the crate's edition. `rustfmt.toml` or `.rustfmt.toml` in the
  crate's directory or the workspace root is used, as with `cargo fmt`, if it
  is part of the crate's [source](/crate2nix/30_building/32_source_filtering/).
* The check runs in its own derivation, `passthru.rustfmt`, before the crate is
  compiled, so a formatting error doesn't wait for the build. The overridden
  build depends on it.
* `rustfmt` defaults to `pkgs.rustfmt`. Pass a different one, e.g. from a
  nightly toolchain for unstable options, as `rustfmt = toolchain;`.
* Generated code (`OUT_DIR`) isn't checked.

Most projects only need to check formatting once for the whole repository,
not per crate. Then a single derivation is simpler and doesn't need crate2nix
at all:

```nix
checks.fmt = pkgs.runCommand "cargo-fmt-check" {
  nativeBuildInputs = [ pkgs.cargo pkgs.rustfmt ];
} ''
  cd ${./.}
  cargo fmt --all --check
  touch $out
'';
```

## Running tests with cargo-nextest

```nix
cargoNix.rootCrate.build.override {
  runTests = true;
  useNextest = true;
  testCrateFlags = [ "--no-fail-fast" ];
}
```

* With `useNextest = true`, crate2nix runs the test binaries that
  [`buildTests`](/crate2nix/30_building/40_tests/#building-the-test-binaries-without-running-them)
  produces with [cargo-nextest](https://nexte.st/) instead of running them
  one after the other.
* crate2nix writes the cargo metadata and the binaries metadata that nextest
  expects, and calls
  `cargo nextest run --binaries-metadata … --cargo-metadata … --workspace-remap .`
  so no cargo build happens inside the derivation.
* `testCrateFlags` are passed to `cargo nextest run`, not to the test binaries,
  so use nextest's syntax (`-E 'test(foo)'`, `--no-fail-fast`, ...).
* `.config/nextest.toml` in the workspace root is used if it is part of the
  source.
* `cargo-nextest` defaults to `pkgs.cargo-nextest`; override it with
  `cargoNextest = ...;`.
* `testInputs`, `testPreRun` and `testPostRun` work as with plain `runTests`.
* Doctests aren't supported by nextest; with `"doc"` in
  [`runTests`](/crate2nix/30_building/40_tests/#choosing-which-tests-run)
  crate2nix runs them separately with `rustdoc --test`.

## Open questions / alternatives

* Implementation of clippy: PR #445 wraps the toolchain's `rustc` with
  `clippy-driver` for the root crate. nixpkgs' `buildRustCrate` meanwhile has
  `useClippy`/`clippy` arguments, which would make the crate2nix side much
  smaller.
* Should `clippyArgs` be merged with the crate's `[lints]` table, or should
  crate2nix forward `[lints]` to `rustc` for normal builds too (cargo does)?
* Should `runClippy` produce a separate check derivation (no deployable
  output, faster `-Zno-codegen`-style check) instead of the normal build?
* Should all three be available as attributes (`workspaceMembers.<name>.clippy`,
  `.fmt`) instead of override flags, so that they show up as distinct flake
  checks without overriding?
* `runRustfmt` per crate vs a single workspace-wide check: is the per-crate
  variant worth having at all?
