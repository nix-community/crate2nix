---
title: Checks of a whole workspace
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal: open for discussion]
Not approved, not implemented. Feedback welcome on
[#578](https://github.com/nix-community/crate2nix/pull/578). This page extends
the approved [Checks](/crate2nix/30_building/50_checks/) proposal for
workspaces: how the checks of all members evaluate without building each
member's dependency graph again, and how to give the checks crate overrides of
their own. It keeps that page's names (`checks.tests`, `checks.doc`,
`checks.clippy`, `clippyArgs`) and [amends](#changes-to-the-approved-page) two
of its points. New names are suggestions.
:::

## Why

A flake that checks a workspace wants, for every member, its tests and clippy
as derivations of their own. With the default `featureUnification = "package"`,
each `build.override { runTests = true; … }` resolves the features and
instantiates the member's whole dependency graph again, so evaluation grows
with the number of members times the size of the graph.

With [`featureUnification = "workspace"`](/crate2nix/30_building/25_feature_unification/)
the members' test builds already share one graph, but only with the crate
overrides of the `Cargo.nix` call. A test-only override, such as a member's
`src` with the fixture files its tests read, gives every member a graph of its
own again. Keeping the shared graph today means importing `Cargo.nix` twice
and calling `internal` functions, which may change in any release.

## Usage

Here the fixtures stay out of the build's source, so changing them rebuilds
only the tests:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    featureUnification = "workspace";
    localCratesFileset = { src, ... }@crate:
      lib.fileset.difference (cargoNix.defaultLocalCratesFileset crate)
        (lib.fileset.maybeMissing (src + "/tests/fixtures"));
    # Applied after the other crate overrides, in test builds only.
    testCrateOverrides = {
      my_server = attrs: {
        # The default files, fixtures included.
        src = lib.fileset.toSource {
          root = ./crates/my_server;
          fileset = cargoNix.defaultLocalCratesFileset { src = ./crates/my_server; };
        };
      };
    };
    # Placeholder name: extra flags for the workspace members in test builds.
    checkRustcOpts = [ "-C" "debug-assertions=on" "-C" "overflow-checks=on" ];
  };
in
{
  checks = lib.concatMapAttrs (name: member: {
    "${name}-tests" = member.checks.tests;
    "${name}-clippy" = member.checks.clippy;
  }) cargoNix.workspaceMembers;
}
```

`nix flake check` then evaluates all members' checks over shared graphs:
each distinct derivation is evaluated once, not once per member and check.
The derivations are the same as when every check builds a graph of its own.

### `testCrateOverrides`

A `Cargo.nix` argument with the shape of `defaultCrateOverrides`. For a crate
it names, its function is called with the crate's attributes **after** the
effective crate overrides (those of the `Cargo.nix` call, or, where those are
nixpkgs' defaults, the ones set with `pkgs.buildRustCrate.override`), and its
result is merged over theirs: both apply. It never applies to `build`.

`member.checks.tests.override { crateOverrides = …; }` replaces the effective
overrides, as for `build`; `testCrateOverrides` still applies after them. An
override that changes the features, the crate overrides or the profile builds
a graph of its own; `checks.<name>.override { }` with unchanged arguments
shares, as `build.override` does with `"workspace"` today.

### Scope

`testCrateOverrides` and `checkRustcOpts` apply to every test build of a
member: `member.checks.*`, `build.override { checks = …; }`, `runTests` and
`buildTests`, so `runTests = [ "lib" ]` stays the same as `checks = [ "lib" ]`.
Both default to nothing (`{ }`, `[ ]`): no existing derivation changes unless
they are set.

### What is built

| Derivation | Built from                                                                                    |
| :--------- | :-------------------------------------------------------------------------------------------- |
| `build`    | the build graph, as today                                                                     |
| test graph | the test features (with what dev-dependencies enable), `testCrateOverrides`, `checkRustcOpts` |
| test build | the member with its dev-dependencies, on the test graph; used by `tests` and `doc`            |
| `tests`    | runs the test build's executables in the member's `src` (with `testCrateOverrides`)           |
| `doc`      | runs `rustdoc --test` with the same test build's library and doctest output                   |
| `clippy`   | the test build once more, with `clippy-driver`                                                |

* **Reuse**: a crate of the test graph is the build graph's derivation when its
  features, per role (built for the target or, with resolver "2", for the build
  platform), are the same as in the build, `testCrateOverrides` doesn't name
  it, `checkRustcOpts` doesn't apply to it, and all its dependencies, build
  dependencies and proc-macros included, are reused. Anything not reused
  spreads upwards: a dev-dependency that enables a feature of `tokio`
  re-evaluates `tokio` and every crate above it; `checkRustcOpts` re-evaluates
  the members and every crate that depends on them.
* **One test build for `checks.tests` and `checks.doc`**: the member compiles
  once, with doctest output when it has a library that can have doctests (not
  `doctest = false`) and `buildRustCrate` supports it (crate2nix's own);
  otherwise `checks.tests` gets a test build without it, and only
  `checks.doc` needs crate2nix's `buildRustCrate`, as approved. With doctest
  output the test build isn't the same derivation as `buildTests`. This
  sharing is for the `member.checks.*` attributes: a `checks = [ … ]` list
  without `"doc"` builds no doctest output, as today, so `runTests` and
  `checks` stay equivalent.
* **Dev-dependencies that depend back on the member** (a test-utilities crate
  that depends on the crate it tests) get the member without its
  dev-dependencies, as with cargo. As the test build is always added on top of
  a graph without dev-dependencies, this also works with "package", where it
  recurses infinitely today.
* **The test run** gets the member's `src` with `testCrateOverrides`: the tests
  run in it, where the fixtures are. Its `target/debug/` binaries come from
  the member's `build`; `CARGO_BIN_EXE_<name>` points to the binaries of the
  test build itself.
* **fmt and custom checks** (`mkCheck`): their `src` has `testCrateOverrides`,
  `testBinaries` is the shared test build, and `build` is the member's `build`.
  A `rustcWrapper` check compiles like `clippy`.

### Changes to the approved page

* `checks.clippy` as an attribute of its own also lints the test targets, like
  `cargo clippy --lib --bins --tests`, as nothing selects a test check for it. So it
  compiles on the test graph, and its dependencies are the build's only where
  reused. `build.override { checks = [ "clippy" ]; }` without a test check
  lints the library and binaries on the build graph, as approved.
* buildRustCrate compiles and runs a crate's build script inside the crate's
  own derivation, so a checked crate's build script is compiled there too, with
  `rustc` and the build dependencies of the graph it compiles on, not taken
  from the normal build.
* "Dependencies built normally and shared with the regular build" holds only
  for the crates the test graph reuses, for the test checks as well.

### Other arguments

* `featureUnification = "package"`: each member has its own build and test
  graph; the checks of one member share its test graph.
* `applyCargoProfiles`, `cargoProfileDefaults`: a crate is reused only if its
  flags are the same in both graphs. With `panic = "abort"`, the build's
  crates get `-C panic=abort` and the test graph's don't (tests always unwind),
  so no crate built for the target is reused; build-time crates still can be.
* `checkRustcOpts` turns on `debug_assert!` and overflow checks in tests of a
  release build: without profiles, `release = true` compiles at
  `-C opt-level=3`, where rustc leaves both off.
* Cross-compilation: build-time crates are reused in the same way, per package
  set. `checks.tests` and `checks.doc` are skipped where the build platform
  can't run them; `checks.clippy` always builds.

## Coming from two imports of `Cargo.nix`

```nix
# Before: a second import for the tests, and internal functions for clippy.
testCargoNix = import ./Cargo.nix {
  inherit pkgs;
  defaultCrateOverrides = testOverrides;
  featureUnification = "workspace";
};
tests = testCargoNix.workspaceMembers.my_server.build.override { runTests = true; };
clippy = testCargoNix.internal.buildCrateInGraph {
  graph = testCargoNix.internal.workspaceBuiltRustCrates.test;
  # ...
};

# After: one import.
cargoNix = import ./Cargo.nix { inherit pkgs testCrateOverrides; featureUnification = "workspace"; };
tests = cargoNix.workspaceMembers.my_server.checks.tests;
clippy = cargoNix.workspaceMembers.my_server.checks.clippy;
```

Test flags added by hand and a hand-written clippy derivation can go.

## Alternatives

**Per member, or one set for the workspace.** `workspaceMembers.<name>.checks`
puts a member's checks next to its `build`, each overridable. A flat
`allWorkspaceMembers.checks` (`{ "<member>-tests" = …; }`) could go straight
into a flake, but fixes a naming scheme and has no per-member override. The
flat set is a few lines of `concatMapAttrs` for users.

**A `testCrateOverrides` argument, or per check.** An argument is known when
`Cargo.nix` is imported, so one test graph serves all members. An override per
check (`checks.tests.override { testCrateOverrides = …; }`) or a function in
the `checks` attribute is closer to `crateOverrides` for `build`, but every
call builds a graph of its own: the cost this page is about. Overrides that
get a flag inside `defaultCrateOverrides` (`attrs: lib.optionalAttrs
attrs.isTest { … }`) need no new argument, but run for the build too, and a
mistake leaks test settings into `build`.

**A test flag on `localCratesFileset`.** Calling it with `forTests = true` for
test builds covers fixtures, the most common test override, without a new
overrides argument. It doesn't cover other test-only settings (inputs,
environment, flags).

**Public graphs instead of `checks`.** Make the shared crate tables public and
stable, e.g. `workspaceGraphs.{build,test}.crates` plus a function that adds a
member with its dev-dependencies. It is the smallest change for users who call
`internal` today, but every user then builds checks, clippy and test overrides
on top of it themselves.

**Reuse automatically, opt-in, or not at all.** Automatic reuse changes no
derivation, only how often one is evaluated; the cost is a more involved graph
construction, which a test can keep honest by comparing every check's
derivation with that of a graph per member. An opt-in argument would let a
reuse bug be turned off, but adds a setting that should make no visible
difference. No reuse, as `internal.workspaceBuiltRustCrates.test` today, is
simpler and evaluates the unchanged crates twice.

**Test flags on the members, on the whole test graph, or none.** On the
members only, the dependencies stay shared with the build. On every crate, the
dependencies' `debug_assert!`s run too, but nothing is shared, so every
dependency compiles twice. None (the default here) tests release builds as
they are deployed.

## Implementation notes

* `[lints]` and `[workspace.lints]`: `Cargo.nix` doesn't carry them today, and
  crate2nix's `buildRustCrate` caps lints at `"allow"` without a `lints`
  table, so `useClippy` alone reports nothing. As approved, generate the
  tables into the crates' configs in `Cargo.nix`.

## Open questions

* Should `checkRustcOpts` default to debug assertions and overflow checks
  (a rebuild of existing test builds)? Is a flag list the right shape, or a
  profile name?
* Should `checks.clippy` stop after the metadata (`--emit=metadata`, as
  `cargo clippy` does), with the build's flags, to skip code generation?
* JSON mode (`lib/build-from-json.nix`) has no `runTests`, profiles or
  `featureUnification`; its `buildTests` takes all dependencies from its one
  build graph, and a dev-dependency that depends back on the member gets the
  member's normal build. Should it get `checks`, `testCrateOverrides` and a
  test graph, or only `checks` on its one graph?
* With "package", should the members' checks share crates across members, as
  `allWorkspaceMembers` does with `builtRustCratesForRoots`, at the cost of
  evaluating all members together?
