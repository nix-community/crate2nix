---
title: Checks of a whole workspace
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal: open for discussion]
Not approved, not implemented. This page extends the approved
[Checks](/crate2nix/30_building/50_checks/) proposal for workspaces: how the
checks of all members evaluate without building each member's dependency graph
again, and how to give the checks crate overrides of their own. The names that
page uses (`checks.tests`, `checks.doc`, `checks.clippy`, `clippyArgs`) stay as
they are. Names introduced here are suggestions; the
[alternatives](#alternatives) and [open questions](#open-questions) are open.
:::

## Why

A flake that checks a workspace wants, for every member, its tests and clippy
as derivations of their own. Built one at a time with
`build.override { runTests = true; … }`, every member's check resolves its
features and instantiates its whole dependency graph again, so evaluation
grows with the number of members times the size of the graph.

With [`featureUnification = "workspace"`](/crate2nix/30_building/25_feature_unification/)
the members' test builds already share one graph, but only with the crate
overrides of the `Cargo.nix` call. A test-only override, such as a member's
`src` with the fixture files its tests read, gives every member a graph of its
own again. Keeping the shared graph today means importing `Cargo.nix` twice
and calling `internal` functions, which may change in any release.

On a large workspace, sharing the graphs this way cut evaluating all members'
tests and clippy about fourfold; reusing the build's crates in the test graph
(below) roughly halved it again (December 2026).

## Usage

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    featureUnification = "workspace";
    # Crate overrides for the checks only, merged over `defaultCrateOverrides`.
    testCrateOverrides = {
      my_server = attrs: {
        src = lib.fileset.toSource {
          root = ./crates/my_server;
          fileset = ./crates/my_server; # with tests/fixtures/
        };
      };
    };
  };
in
{
  checks = lib.concatMapAttrs (name: member: {
    "${name}-tests" = member.checks.tests;
    "${name}-clippy" = member.checks.clippy;
  }) cargoNix.workspaceMembers;
}
```

`nix flake check` then evaluates all members' checks over shared graphs of
crate derivations: each crate is instantiated once, not once per member and
check. The derivations are the same as when every check builds a graph of its
own; only evaluation is cheaper.

`member.checks.<name>.override { … }` keeps working as the approved page
describes. It takes the arguments of `build`, and the result gets a graph of its
own, as `build.override` does today.

### `testCrateOverrides`

A new `Cargo.nix` argument with the shape of `defaultCrateOverrides`. It applies
to every crate in the checks' graphs (the test executables, the crate the tests
run, clippy, the doctests), never to `build`. A crate it doesn't name is built
with `defaultCrateOverrides` alone.

### What is built

| Graph            | Crates                                                                                   |
| :--------------- | :--------------------------------------------------------------------------------------- |
| build            | as today: `build` of every member                                                        |
| test             | the test features (with those enabled by dev-dependencies), with `testCrateOverrides`    |
| the tested crate | the member with its dev-dependencies, on top of the test graph                           |
| clippy           | the tested crate once more with `clippy-driver`, on top of the test graph                |

* **Reuse**: a crate in the test graph whose features are its features in the
  build, that `testCrateOverrides` doesn't name, and whose dependencies are all
  reused, is the build's derivation: evaluated once for both. Typically
  that leaves only the members and the few crates whose features a
  dev-dependency changes to evaluate a second time.
* **Dev-dependencies that depend back on the member** (a test-utilities crate
  that depends on the crate it tests) get the member without its
  dev-dependencies, as with cargo. Since the tested crate is always added on
  top of a graph without dev-dependencies, this also works with
  `featureUnification = "package"`, where it recurses infinitely today.
* **clippy** compiles only the member, with its test targets; its
  dependencies come from the test graph. It needs crate2nix's
  `buildRustCrate`, as the approved page says.
* **The crate the tests run** (for `CARGO_BIN_EXE_<name>`) is the member's
  `build`, unless `testCrateOverrides` names the member: then it is the member
  with those overrides.

### Flags of the test build

The test graph is built with the cargo profile that `runTests` uses today (see
[Profiles](/crate2nix/30_building/60_profiles/)), so that its dependencies can
be the build's. On top of it, the workspace members in the test graph get
`-C debug-assertions=on -C overflow-checks=on` where the profile turns them
off (the default `release = true` does), so that tests catch overflows and
`debug_assert!`s even in a release build. A `Cargo.nix` argument,
`checkRustcOpts` (placeholder name), replaces these flags; `[ ]` turns them
off. As `checks` is new, this changes no existing derivation.

### Other arguments

* `featureUnification = "package"`: each member has its own build and test
  graph, as today; the checks of one member share its test graph.
* `buildRustCrateForPkgs` builds all graphs; for the test graph it gets
  `testCrateOverrides` as its `defaultCrateOverrides`.
* `applyCargoProfiles`, `cargoProfileDefaults`: a crate is reused only if its
  profile flags are the same in both graphs too. With a profile whose test
  settings differ from the build's (e.g. `cargoProfile = "dev"`, tested with
  `test`), the test graph shares nothing with the build, and stays correct.
* Cross-compilation: the build-time crates (proc-macros, build dependencies)
  are reused in the same way, per package set. `checks.tests` and `checks.doc`
  are skipped where the build platform can't run them; `checks.clippy` always
  builds.
* `lib/build-from-json.nix` gets the same argument and attributes.

## Coming from two imports of `Cargo.nix`

```nix
# Before: a second import for the tests, and internal functions for clippy.
testCargoNix = import ./Cargo.nix { inherit pkgs; defaultCrateOverrides = testOverrides; featureUnification = "workspace"; };
tests = testCargoNix.workspaceMembers.my_server.build.override { runTests = true; };
clippy = testCargoNix.internal.buildCrateInGraph { graph = testCargoNix.internal.workspaceBuiltRustCrates.test; … };

# After: one import.
cargoNix = import ./Cargo.nix { inherit pkgs testCrateOverrides; featureUnification = "workspace"; };
tests = cargoNix.workspaceMembers.my_server.checks.tests;
clippy = cargoNix.workspaceMembers.my_server.checks.clippy;
```

Test flags added by hand and the `RUSTC_DRIVER` export for clippy can go.

## Alternatives

**Where the checks are: per member, or one attribute set for the workspace.**
`workspaceMembers.<name>.checks.<check>` (above, and in the approved page)
puts a member's checks next to its `build` and `buildTests`, and each can be
overridden. A workspace-level set, e.g. `allWorkspaceMembers.checks` as
`{ "<member>-tests" = …; }`, could go straight into a flake's `checks`, but
it fixes a naming scheme for users' flakes and has no per-member override,
like `allWorkspaceMembers` today. Both can coexist; the flat set is a few
lines of `concatMapAttrs` for users.

**How test overrides are given: a `Cargo.nix` argument, or per check.**
`testCrateOverrides` is known when `Cargo.nix` is imported, so one test graph
can be built for all members. An override per check, e.g.
`checks.tests.override { testCrateOverrides = …; }`, or a function in the
`checks` attribute, is closer to how `crateOverrides` works for `build`, but
every call builds a graph of its own: the evaluation cost this page is about.
A third way, overrides that get a flag (`attrs: lib.optionalAttrs attrs.isTest
{ … }`) inside `defaultCrateOverrides`, needs no new argument, but every
override is called for the build too, and a mistake leaks test settings into
`build`.

**Reusing the build's crates: automatically, opt-in, or not at all.**
Automatic reuse (above) changes no derivation, only how often one is
evaluated, so there is nothing for users to choose; the cost is a more
involved graph construction in `Cargo.nix`, which a test can keep honest by
comparing every check's derivation with that of a graph per member. An
opt-in argument (e.g. `reuseBuildCrates = true`) would let a bug in reuse be
turned off, but adds a setting that should make no visible difference. No
reuse keeps the test graph as `internal.workspaceBuiltRustCrates.test` is
today: simpler, with roughly twice the evaluation of the shared graph alone.

**Test flags: on the members, on the whole test graph, or none.** Flags on
the members only (above) keep the dependencies shared with the build. The
same flags on every crate of the test graph also check the dependencies'
`debug_assert!`s, but nothing is shared with the build, so all dependencies
compile twice. No extra flags, as `runTests` today, tests release builds as
they are deployed, and leaves the flags to `testCrateOverrides`.

## Open questions

* Should the members of the test graph get the extra flags by default, and is
  `checkRustcOpts` the right shape (a flag list), or a profile name?
* `Cargo.nix` doesn't carry the `[lints]` tables, and `useClippy` reports
  nothing while lints are capped. Should crate2nix generate the tables into
  the crates' configs, so that `checks.clippy` sees them as `cargo clippy`
  does, or is `clippyArgs` enough?
* Should `checks.clippy` compile with `-C opt-level=0`? Lints run before code
  generation, so the result is the same and nothing runs the output.
* With `featureUnification = "package"`, should the members' checks share
  crates across members, as `allWorkspaceMembers` does with
  `builtRustCratesForRoots`, at the cost of evaluating all members together?
