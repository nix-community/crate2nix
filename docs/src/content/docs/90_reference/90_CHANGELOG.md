---
title: CHANGELOG
description: A list of all major changes per version.
---

## Unreleased

### rust-analyzer

* `rustProjectJson` is a `rust-project.json` for rust-analyzer, with the crate graph of
  `Cargo.nix` and the sources, build script results and proc-macros of the Nix build.
  `rustProject.check` in `crate2nixConfig` chooses the commands for checking and for
  running tests, by default cargo with the toolchain of the build. Generate `Cargo.nix`
  again to use it. See [rust-analyzer](/crate2nix/30_building/70_rust_analyzer/).
  ([#268](https://github.com/nix-community/crate2nix/issues/268))
* The default source filter ignores files named `rust-project.json`. Crates whose
  source contains one are rebuilt once.
* `Cargo.nix` records `hasBuildScript = true` for crates with a build script. It is in
  `crateGraphJson`, too, and changes no builds.

### Tests

* `test.engine = "nextest"` in `crate2nixConfig` runs the tests of the checks `tests` and
  `testTargets` and of `runTests` with [cargo-nextest](https://nexte.st), configured by
  `test.nextest`, on the same test build. Nothing changes without it. Integration
  tests with `harness = false` run as programs, as with libtest, unless their target has
  `engine = "nextest"`. Adding, removing or renaming a test target in one member doesn't
  run the checks of other members again, unless their filtersets may name it. See
  [cargo-nextest](/crate2nix/37_testing/35_nextest/).
* `checks.testGroups` with `test.groups.<group>` runs groups of tests, chosen by a filterset
  of cargo-nextest, in derivations of their own, with their own packages, variables and
  commands, e.g. a PostgreSQL server; `rest` has all tests that no group selects. The check
  `testGroupsDisjoint` fails if a test is in several groups. A group can be divided into
  `partitions`. See [Groups](/crate2nix/37_testing/35_nextest/#groups).

### Development shells

* `devInputs` of `rootCrate` and of the `workspaceMembers`, and
  `allWorkspaceMembersDevInputs`, collect the toolchain, native libraries, tools and
  environment variables of the crates for the `inputsFrom` of your `mkShell`, so that
  cargo builds in the shell what Nix builds. `devInputs` in a layer of `crate2nixConfig`
  changes only the shell. See [Development shell](/crate2nix/30_building/60_dev_shell/).
  ([#111](https://github.com/nix-community/crate2nix/issues/111))
* `crate2nix.addToDevshells` of the flake-parts module adds them to shells of
  [devshell's flake-parts module](https://flake.parts/options/devshell.html), with the
  environment variables that setup hooks set, which devshell doesn't run. See
  [With devshell](/crate2nix/30_building/60_dev_shell/#with-devshell).
  ([#111](https://github.com/nix-community/crate2nix/issues/111))

### Fixes

* `CARGO_CRATE_NAME` is now right for all targets with [crate2nix's
  `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/), which
  `baseConfig = "0.16"` uses if the `Cargo.nix` doesn't embed crate2nix's
  library: also for binaries not named like the package, integration tests,
  examples, benchmarks and build scripts, not only for the library
  ([#158](https://github.com/nix-community/crate2nix/issues/158)). A
  value that you set yourself still applies to all targets. All crates built with
  crate2nix's `buildRustCrate` are rebuilt once. nixpkgs' still uses the library's
  name for all targets.
* `jemalloc-sys` is now reproducible in the Linux sandbox with [crate2nix's
  `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/), and so are other
  crates that only differed in the logs of their build script
  ([#114](https://github.com/nix-community/crate2nix/issues/114)). Of the output of a
  build script, `<crate>.opt` has only the lines that start with `cargo:` now, and
  autoconf's `config.log` is empty, also for hooks from `postConfigure` on. The build
  log still shows the whole output. This rebuilds all crates once, too.
* Crates with a directory `deps` or `buildDeps` next to their `Cargo.toml` now build
  with [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/).
  Before, they failed with `cannot overwrite directory`, and a file of that name was
  replaced by a link.
* Integration tests with `harness = false` now run, and their exit code decides, with
  [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/) and a
  regenerated `Cargo.nix`. Before, they were compiled with libtest's harness, ran no
  tests and always passed, so **checks can fail now that passed before**. nixpkgs'
  `buildRustCrate` still does that; the evaluation then warns about it. See [Tests without
  libtest's harness](/crate2nix/37_testing/20_tests/#tests-without-libtests-harness).

### Performance

* Crates with many transitive dependencies build faster with [crate2nix's
  `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/): it links the
  dependencies with a few processes instead of up to four for each. For a crate
  with 795 dependencies, that takes 0.07 s instead of 3.4 s. The gain is largest for
  Clippy checks, which compile little. This rebuilds all crates once, too.

### Documentation

* The [flake template](/crate2nix/10_getting_started/20_flake_template_new/) is no
  longer marked experimental. Its page explains why its `flake.lock` has many
  inputs. crate2nix's checks now also test the template in a workspace.

## 0.16.0 (2026-12-20)

crate2nix 0.16.0

* **Nix evaluation** is faster for large workspaces.
* **[`crate2nixConfig`][v016-crate2nix-config]** provides versioned defaults and layered overrides
  for all crates, local crates and individual crates.
* **[Cargo profiles][v016-profiles]** control compiler settings for builds and tests.
* **[Checks][v016-checks]** cover tests, doctests, Clippy and formatting.

### Faster Nix evaluation

These timings measure Nix evaluation and exclude compilation.

| Workload | Before | After |
| --- | ---: | ---: |
| [300 members with 100 shared crates][v016-build-benchmark] | 13.3 s | 0.53 s |
| The same members including test builds | 23.4 s | 0.80 s |
| [All checks for 244 members][v016-check-benchmark] | 10 s | 0.9 s |

Single-member evaluation time was unchanged in the 300-member benchmark.
The 244-member benchmark compared [`cargoNix.checks`][v016-selecting-checks]
with [`allWorkspaceMembersChecks.checks`][v016-workspace-checks] using
per-package feature resolution. Both produced the same derivations.

* **Workspace evaluation** improved with [workspace-wide sharing](https://github.com/nix-community/crate2nix/pull/540)
  and [shared checks](https://github.com/nix-community/crate2nix/pull/621) by [@kolloch].
* **Shared builds** for workspace members came from [@varunshahdev]
  in [#497](https://github.com/nix-community/crate2nix/pull/497).
* **Feature resolution** was [optimized](https://github.com/nix-community/crate2nix/pull/489) by [@Kranzes].

The 300-member benchmark used [`featureUnification = "workspace"`][v016-feature-unification],
the setting enabled by the 0.16 base config. Resolving features once for
the workspace lets members share dependency builds and can improve cache reuse.

### Migrating to 0.16

After updating crate2nix, rerun [`crate2nix generate`][v016-generating]
and commit any changes to `Cargo.nix` and `crate-hashes.json`.

**We recommend the [0.16 base config][v016-base-configs-baseconfig].**
Add this setting to [`crate2nix-config.nix`][v016-crate2nix-config] next to `Cargo.nix`.

```nix
{
  baseConfig = "0.16";
}
```

The 0.16 base config enables

* **Workspace-wide feature resolution** to share dependencies across members.
* **Cargo profiles** with Cargo's defaults.
* **[Cargo configuration][v016-cargo-config]** from `.cargo/config.toml`.
* **Test checks** for local crates.
* **[Source filtering][v016-nested-crates]** to exclude nested crates from their parent's source.

You can override each setting. Expect a rebuild when you opt in.
Before enabling filtering, check whether any [parent crates read nested files](#nested-crates-and-source-filtering).

[v016-build-benchmark]: https://github.com/nix-community/crate2nix/commit/15828b3a603a9fdab9fb116f2077755416555796
[v016-check-benchmark]: https://github.com/nix-community/crate2nix/commit/d1159138a46062bd9d390ec9ff7c93b804d6d845
[v016-crate2nix-config]: https://nix-community.github.io/crate2nix/0.16/30_building/20_crate2nix_config/
[v016-profiles]: https://nix-community.github.io/crate2nix/0.16/32_configuring/60_profiles/
[v016-checks]: https://nix-community.github.io/crate2nix/0.16/37_testing/10_checks/
[v016-examples-and-benches]: https://nix-community.github.io/crate2nix/0.16/37_testing/40_examples_and_benches/
[v016-feature-unification]: https://nix-community.github.io/crate2nix/0.16/32_configuring/20_feature_unification/
[v016-base-configs-baseconfig]: https://nix-community.github.io/crate2nix/0.16/30_building/20_crate2nix_config/#base-configs-baseconfig
[v016-cargo-config]: https://nix-community.github.io/crate2nix/0.16/32_configuring/70_cargo_config/
[v016-workspace-checks]: https://nix-community.github.io/crate2nix/0.16/30_building/10_building_binaries/#checking-all-workspace-members
[v016-selecting-checks]: https://nix-community.github.io/crate2nix/0.16/37_testing/10_checks/#selecting-checks
[v016-generating]: https://nix-community.github.io/crate2nix/0.16/20_generating/10_generating/
[v016-nested-crates]: https://nix-community.github.io/crate2nix/0.16/32_configuring/50_source_filtering/#nested-crates
[v016-builds]: https://nix-community.github.io/crate2nix/0.16/30_building/10_building_binaries/#building-all-or-many-workspace-members

[v016-crateconfig-and-crate-confignix]: https://nix-community.github.io/crate2nix/0.16/90_reference/50_compatibility/#crateconfig-and-crate-confignix
[v016-tests]: https://nix-community.github.io/crate2nix/0.16/37_testing/20_tests/
[v016-rustfmt]: https://nix-community.github.io/crate2nix/0.16/37_testing/10_checks/#rustfmt
[v016-a-runner-a-test-in-a-nixos-vm]: https://nix-community.github.io/crate2nix/0.16/37_testing/30_test_binaries/#a-runner-a-test-in-a-nixos-vm
[v016-one-derivation-per-test-target]: https://nix-community.github.io/crate2nix/0.16/37_testing/10_checks/#one-derivation-per-test-target
[v016-exporting-the-resolved-crate-graph]: https://nix-community.github.io/crate2nix/0.16/30_building/10_building_binaries/#exporting-the-resolved-crate-graph
[v016-settings-for-the-crates-of-the-target]: https://nix-community.github.io/crate2nix/0.16/32_configuring/40_build_platform_crates/#settings-for-the-crates-of-the-target
[v016-settings-of-the-whole-build]: https://nix-community.github.io/crate2nix/0.16/30_building/20_crate2nix_config/#settings-of-the-whole-build
[v016-the-profile-of-the-tests]: https://nix-community.github.io/crate2nix/0.16/32_configuring/60_profiles/#the-profile-of-the-tests
[v016-a-test-that-needs-a-database]: https://nix-community.github.io/crate2nix/0.16/37_testing/20_tests/#a-test-that-needs-a-database
[v016-validation-and-warnings]: https://nix-community.github.io/crate2nix/0.16/90_reference/40_crate2nix_config_semantics/#validation-and-warnings
[v016-build-scripts-target-atomics-and-features]: https://nix-community.github.io/crate2nix/0.16/30_building/90_build_rust_crate/#build-scripts-target-atomics-and-features
[v016-using-another-cargolock]: https://nix-community.github.io/crate2nix/0.16/20_generating/20_auto_generating/#using-another-cargolock
[v016-only-some-kinds-of-tests]: https://nix-community.github.io/crate2nix/0.16/37_testing/20_tests/#only-some-kinds-of-tests
[v016-doctests]: https://nix-community.github.io/crate2nix/0.16/37_testing/20_tests/#doctests
[v016-test-binaries]: https://nix-community.github.io/crate2nix/0.16/37_testing/30_test_binaries/
[v016-recommended-setup]: https://nix-community.github.io/crate2nix/0.16/10_getting_started/10_recommended_setup/
[v016-choosing-a-toolchain]: https://nix-community.github.io/crate2nix/0.16/35_toolchains/10_choosing_a_toolchain/
[v016-build-rust-crate]: https://nix-community.github.io/crate2nix/0.16/30_building/90_build_rust_crate/
[v016-feature-resolver]: https://nix-community.github.io/crate2nix/0.16/32_configuring/10_choosing_features/#feature-resolver
[v016-workspace-hack-crates]: https://nix-community.github.io/crate2nix/0.16/32_configuring/20_feature_unification/#workspace-hack-crates
[v016-source-filtering]: https://nix-community.github.io/crate2nix/0.16/32_configuring/50_source_filtering/
[v016-faster-ifd-manifestsonly]: https://nix-community.github.io/crate2nix/0.16/20_generating/20_auto_generating/#faster-ifd-manifestsonly
[v016-webassembly]: https://nix-community.github.io/crate2nix/0.16/30_building/40_webassembly/
[v016-cargoprofiledefaults]: https://nix-community.github.io/crate2nix/0.16/32_configuring/60_profiles/#cargoprofiledefaults
[v016-known-limitations]: https://nix-community.github.io/crate2nix/0.16/30_building/90_build_rust_crate/#known-limitations
[v016-proc-macro-workspace-members]: https://nix-community.github.io/crate2nix/0.16/32_configuring/40_build_platform_crates/#proc-macro-workspace-members
[v016-private-registries]: https://nix-community.github.io/crate2nix/0.16/32_configuring/80_private_registries/
[v016-api-docs]: https://nix-community.github.io/crate2nix/0.16/30_building/50_api_docs/
[v016-api-docs-workspace]: https://nix-community.github.io/crate2nix/0.16/30_building/50_api_docs/#documenting-the-workspace

### Breaking changes

Also review [fixes that may break existing builds](#fixes-that-may-break-existing-builds)
if your project may unknowingly rely on a bug or unexpected behavior in an edge case.

#### Removed non-functional `crateConfig` argument

Version 0.15 accepted `crateConfig` but ignored it. Passing it to `Cargo.nix` now raises an error.
Use [`crate2nixConfig`][v016-crate2nix-config] for settings such as `allCrates.extraRustcOpts`. See
[`crateConfig` and `crate-config.nix`][v016-crateconfig-and-crate-confignix].

#### CLI exit codes and help output

The [move to clap 4](https://github.com/nix-community/crate2nix/pull/520)
keeps all subcommands, flags and defaults. Shell completions use `clap_complete`.

| Interface | Change |
| --- | --- |
| Exit status | Usage errors now return 2. Other errors still return 1. |
| Help and errors | The version header is gone. The usage heading is now `Usage:`. |
| Options | Options appear in definition order. Value names use uppercase, e.g. `--output <OUTPUT>`. |

### Deprecations

#### `crate2nix.json` renamed to `crate2nix-generate.json`

Use `crate2nix-generate.json` for generator settings. The old name still
works in 0.16.0, but `crate2nix` and `generatedCargoNix` warn about it.
Having both files is an error. A future release will drop the old name.

To migrate, run `git mv crate2nix.json crate2nix-generate.json`, then
`crate2nix generate`. This also updates older `crate2nix-sources.nix`
files that only read the old name. If you import one before regenerating,
run `crate2nix source generate` first.

`crate2nix source add` updates an existing `crate2nix.json`. For new
projects, it creates `crate2nix-generate.json`.

#### `release` argument of `Cargo.nix`

The [0.16 base config][v016-base-configs-baseconfig] enables Cargo profiles and sets
`testCargoProfile = "test"`.

* **Normal builds** use `"release"` by default (`cargoProfile = null`, `release = true`).
  Setting `release = false` selects `"dev"`.
* **Test builds** use the build profile when `testCargoProfile` is unset.
* **Profile selection** uses [`cargoProfile`][v016-profiles]. Setting it explicitly
  enables Cargo profiles. Remove any explicit `release` argument first, since it takes precedence.

### New features

* [Build the standard library from source](/crate2nix/35_toolchains/40_build_std/)
  with two new settings. `generateEnv` in `generatedCargoNix` and
  `appliedCargoNix` sets environment variables during generation.
  `workspaceMember` in `crate2nixConfig` layers selects the crate's directory
  in `src`, either explicitly or from the local crate's recorded path.

* [@kolloch] introduced [`crate2nixConfig`](https://github.com/nix-community/crate2nix/pull/588) and
  [base configs](https://github.com/nix-community/crate2nix/pull/591).
* [@kolloch] added [Cargo profiles](https://github.com/nix-community/crate2nix/pull/567)
  and [configurable checks](https://github.com/nix-community/crate2nix/pull/599).

* [#640](https://github.com/nix-community/crate2nix/pull/640) by [@Robotcell]: `crate2nix
  generate --no-locked` doesn't pass `--locked` to `cargo metadata`, which may
  then create or update `Cargo.lock`. `--locked` stays the default; if both are
  given, the last one wins. Library users set `GenerateConfig::locked`.

* **[Rust tests][v016-tests]** now have stable support for
  * **Checks** including `tests`, `doctests`, `clippy`, `clippyTests`, `fmt` and `testTargets`.
  * **Configuration** through `test.run` (including runners) and `test.build`.
  * **Test builds** with `testBuildOnly` and its `tests.json`.
  * **Test execution** with workspace members' `runTests` and `testRunner`,
    and test selection through `build.override`'s `runTests` list.

* [Issue #115](https://github.com/nix-community/crate2nix/issues/115): API docs
  with rustdoc. Workspace members have `doc` (like `cargo doc --no-deps`) and
  `docWithDependencies` (like `cargo doc`), with the HTML in `share/doc`, and
  the `docs` check (`checks.docs.enable`, with `checks.docs.args`, by default
  `-Dwarnings`) fails on rustdoc's warnings. crate2nixConfig's `doc` block
  sets `rustdocFlags`, `includeInDependents` and `features` (`"build"`,
  `"all"` or a list). The `rustdocflags` of `.cargo/config.toml` apply to the
  docs and the doctests. They need crate2nix's `buildRustCrate`, which got
  the `rustdocOf` argument. For them, `Cargo.nix` records `doc = false` of
  libraries and binaries, and all features of local crates. The flake-parts
  module adds the packages `"<member>-doc"` (`docWithDependencies`) with
  `crate2nix.packages.enable`. See [API documentation][v016-api-docs].
* `allWorkspaceMembersDoc`: the API docs of all workspace members and their
  dependencies in one tree, like `cargo doc --workspace`, with the features
  resolved once for all members, each with its `doc.features`; with
  `featureUnification = "workspace"` and the features of `build`, it shares
  the crates of `build`. Also in JSON mode. The flake-parts module adds it
  as the package `doc` with `crate2nix.packages.enable`. See [Documenting the
  workspace][v016-api-docs-workspace].
* [Issue #449](https://github.com/nix-community/crate2nix/issues/449) by [@jrobsonchase]: The `fmt`
  check (`checks.fmt.enable`): `rustfmt --check` on the sources of all targets
  of a workspace member and the modules they declare, like
  `cargo fmt --check`, with the workspace's `rustfmt.toml` and the rustfmt of
  crate2nixConfig's `toolchain`. For it, `Cargo.nix` records the root files of
  the targets of the workspace members (`sourceRoots`). See
  [Rustfmt][v016-rustfmt].
* Runners for tests (`test.run.<kind>.<target>.runner` of crate2nixConfig): a
  function that builds the derivation that runs a test target, e.g. a NixOS VM
  test, with a `runScript` that runs the test as the `tests` check does. The
  target is then a check of its own, `"<member>-test-<kind>-<target>"`, and not
  part of `tests`. See [A
  runner][v016-a-runner-a-test-in-a-nixos-vm].
* The `testTargets` checks (`checks.testTargets.enable` of crate2nixConfig):
  each test target of a workspace member (the library's unit tests, each
  binary's, each integration test) runs in a derivation of its own,
  `workspaceMembers.<member>.checks.testTargets.<kind>.<target>` and
  `cargoNix.checks."<member>-test-<kind>-<target>"`, with the test build and
  the `test.run` settings of the `tests` check. For it, `Cargo.nix` records
  whether a workspace member has a library (`hasLib`) and the integration tests
  that buildRustCrate builds (`integrationTestNames`). The `checks` of a
  member hold them as an attribute set, `testTargets`; [`cargoNix.checks`][v016-selecting-checks] has
  only derivations. See [One derivation per test
  target][v016-one-derivation-per-test-target].
* [Issue #284](https://github.com/nix-community/crate2nix/issues/284): Examples
  and benchmarks. Workspace members (and `rootCrate`) have `examplesBuild`
  (like `cargo build --examples`, into `examples/`) and `benchesBuild` (like
  `cargo bench --no-run`, into `benches/`), built with the dev-dependencies
  and crate2nix's `buildRustCrate` (its new `buildTargets` argument). The
  opt-in checks `examples` and `benches` (`checks.examples.enable`,
  `checks.benches.enable`) build them; `benches` runs each benchmark once in
  test mode, with crate2nixConfig's `bench.run`. `example.build`,
  `bench.build`, `example.targets.<name>.enable` and
  `bench.targets.<name>.enable` configure them, and `benchCargoProfile`
  (default `"bench"`, like `cargo bench`) chooses the profile of the
  benchmarks. The flake-parts module adds `"<member>-examples"` and
  `"<member>-benches"` packages with `crate2nix.packages.enable`. For them,
  `Cargo.nix` records the examples and benchmarks of the workspace members
  (`examples`, `benches`): regenerate it. See [Examples and
  benchmarks][v016-examples-and-benches].
* [Issue #332](https://github.com/nix-community/crate2nix/issues/332) by [@jalil-salame]: Out-of-tree
  `Git` and `Nix` sources take a `subdirectory` in `crate2nix-generate.json`
  (`crate2nix source add git|nix --subdirectory <dir>`), for a repository
  whose `Cargo.toml` isn't at its root: `crate2nix generate` reads the
  `Cargo.toml` in that directory of the source. Sources without it are
  unchanged.
  An older crate2nix ignores `subdirectory`, and its `crate2nix source add`
  or `remove` drops it from the file, so everyone who generates `Cargo.nix`
  for the project needs this version or later once a source has one. For
  the Rust library: `config::Source::Git` and `Source::Nix` have the new
  field, and `sources::git_io_source_in_subdirectory` takes it.

* `Cargo.nix` exposes `crateGraph`, a function that exports the resolved
  crate graph of the current configuration as JSON-compatible data, and
  `crateGraphJson`, a derivation writing it as JSON for all workspace
  members. See [Exporting the resolved crate graph][v016-exporting-the-resolved-crate-graph].

* [#645](https://github.com/nix-community/crate2nix/pull/645):
  `targetPlatform` in every layer of `crate2nixConfig`
  (e.g. `allCrates.targetPlatform.extraRustcOpts`), the counterpart of
  `buildPlatform`: settings for all crates except those that run during the
  build (proc-macros, build dependencies and what they depend on), e.g. the
  compiler and the flags of Kani or Miri, or `-C target-cpu`. Also in JSON mode.
  See [settings for the crates of the
  target][v016-settings-for-the-crates-of-the-target].
  Thank you, [@lovesegfault], for the use case in [#481](https://github.com/nix-community/crate2nix/pull/481).
  An opt-in [Kani sample](https://github.com/nix-community/crate2nix/tree/master/sample_projects/kani_target_platform)
  verifies a crate2nix-built library with Kani's standalone driver, while
  its build script and proc-macro use the matching ordinary Rust compiler.
* `featureUnification = "metadata"`: every crate gets the features that
  `cargo metadata` resolved when `Cargo.nix` was generated, as in JSON mode,
  instead of resolving features at evaluation time. All builds, test builds
  and build-platform crates share one build of each crate. Pass features to
  `crate2nix generate`; `rootFeatures` and other `features` are refused.
  `Cargo.nix` records the feature options it was generated with as
  `internal.cargoMetadataFeatureOptions`. See "Features from cargo metadata"
  in the feature unification docs.
* `workspaceMembers.<m>.testRunner` (and `rootCrate.testRunner`): a program
  for `nix run` that runs the test executables of `testBuildOnly` outside of
  Nix, in the crate's directory in the checkout, with `CARGO_MANIFEST_DIR`
  and `INSTA_WORKSPACE_ROOT` set to it, e.g. to write new snapshots of insta
  and review them with `cargo insta review`. See "Updating snapshot tests
  (insta)" in the tests docs.
* [#588](https://github.com/nix-community/crate2nix/pull/588):
  `crate2nixConfig`, settings for crates as a module of the nixpkgs module
  system. The new `Cargo.nix` arguments `crate2nixConfig` and
  `crate2nixConfigFile` (default `./crate2nix-config.nix`) take settings for
  all crates, the local ones, the dependencies, or crates by name and
  (partial) version, also only for the build platform or the test graph.
  Lists such as `extraRustcOpts` and `buildInputs` are appended, different
  values are a conflict that `lib.mkDefault`/`lib.mkForce` resolve, and
  unknown crates and settings are errors with suggestions. Layers can use
  module arguments such as `pkgs`, e.g.
  `localCrates = { pkgs, ... }: { buildInputs = [ pkgs.openssl ]; }`.
  `buildInputs`, `nativeBuildInputs`, `extraRustcOpts` and
  `extraRustcOptsForBuildRs` are passed as arguments of `buildRustCrate`, so
  crate overrides that set these lists, like nixpkgs' override of
  `openssl-sys`, don't replace them; the config's flags come after those of
  the crate overrides
  ([#603](https://github.com/nix-community/crate2nix/pull/603)).
  Without a config, nothing changes. See
  [crate2nixConfig][v016-crate2nix-config].
* [#589](https://github.com/nix-community/crate2nix/pull/589): the settings
  of the whole build (`rootFeatures`, `cargoProfile`, `dotCargoConfig`, …)
  are options of `crate2nixConfig`, e.g. in `crate2nix-config.nix`. Those
  that were arguments of `Cargo.nix` in 0.15 (`rootFeatures`,
  `targetFeatures`, `extraTargetFlags`, `buildRustCrateForPkgs`,
  `defaultCrateOverrides`) still are, and a passed argument beats the
  modules. The settings added since 0.15 (`featureUnification`,
  `resolverVersion`, `cargoProfile`, `cargoProfiles`, `applyCargoProfiles`,
  `cargoProfileDefaults`, `dotCargoConfig`, `localCratesSrc`,
  `localCratesFileset`) are options only: pass them to one import as
  `crate2nixConfig = { cargoProfile = "dev"; }`. See
  [Settings of the whole build][v016-settings-of-the-whole-build].
* [#590](https://github.com/nix-community/crate2nix/pull/590):
  JSON mode (`lib/build-from-json.nix`) takes `crate2nixConfig` and
  `crate2nixConfigFile` too, with the same layers, merging and validation
  as the generated `Cargo.nix`.
* [#301](https://github.com/nix-community/crate2nix/pull/301) by [@edef1c] proposed running tests
  in debug mode. The new
  `crate2nixConfig` option
  [`testCargoProfile`][v016-the-profile-of-the-tests]
  chooses the cargo profile of the test builds (`runTests`, `testBuildOnly`,
  the test checks), like `cargo test --profile`: `testCargoProfile = "test"`
  builds unoptimized tests with debug assertions, like `cargo test`, while
  `build` stays `release`. Without it, tests use `cargoProfile` as before.
  `baseConfig = "0.16"` sets it to `"test"`.
* [#591](https://github.com/nix-community/crate2nix/pull/591):
  `crate2nixConfig.baseConfig = "0.16"` opts into new defaults: build like
  cargo (cargo profiles with cargo's defaults, `.cargo/config.toml`), resolve
  the features of all workspace members together (`featureUnification =
  "workspace"`) and show the warnings of the workspace's own crates.
  Every setting can still be changed; without a base config, nothing
  changes.
* [#592](https://github.com/nix-community/crate2nix/pull/592),
  [#629](https://github.com/nix-community/crate2nix/pull/629):
  `crate2nix generate --no-embed-lib` (or `"embedLib": false` in
  `crate2nix-generate.json`, or `embedLib = false` of `generatedCargoNix`)
  generates a `Cargo.nix` without crate2nix's Nix library (about 6,800
  lines less), which takes it as its `crate2nixLib` argument instead, e.g.
  `crate2nixLib = crate2nix.lib;`. By default, it uses the library of the
  crate2nix that generated it if that is in the store, and otherwise, if
  generated by the crate2nix of its flake, fetches it from GitHub, from the
  commit that generated it and pinned by its hash. So it works without
  passing `crate2nixLib`, also in pure evaluation.
  `--no-crate2nix-lib-default` leaves the default out for files kept in a
  repository; `--crate2nix-lib-path <dir>` makes the library in `<dir>`, a
  Nix path relative to `Cargo.nix`, the default, for repositories that
  contain crate2nix.
* [#593](https://github.com/nix-community/crate2nix/pull/593):
  a flake-parts module, `crate2nix.flakeModules.default`:
  `perSystem.crate2nix.cargoNix` and `perSystem.crate2nix.config` call a
  generated `Cargo.nix` with a `crate2nixConfig` (and crate2nix's library);
  `perSystem.crate2nix.packages.enable` adds packages for the workspace
  members.
* [#598](https://github.com/nix-community/crate2nix/pull/598):
  the `[lints]` of Cargo.toml. `crate2nix generate` writes the `[lints]` of
  local crates (with `lints.workspace = true` resolved) into `Cargo.nix` and
  the JSON output, and the new `crate2nixConfig` option `lints = "cargo"`
  passes their `rust` and `clippy` lints to `buildRustCrate`, as cargo
  does; `lints` also takes a table of its own. The base config `"0.16"`
  sets `localCrates.lints = "cargo"`. Without it,
  `[lints]` are ignored as before.
* [#599](https://github.com/nix-community/crate2nix/pull/599): Checks.
  `crate2nixConfig` decides which checks a workspace member has
  (`checks.<name>.enable`, merged per crate like the other settings);
  `workspaceMembers.<member>.checks.<check>` and the flat [`cargoNix.checks`][v016-selecting-checks]
  (`"<member>-<check>"`, for a flake's `checks`) are derivations of their
  own, never part of `build`. The first check is `tests`: all test
  executables of the member, run in the `checkPhase` with `runHook
  preCheck`/`postCheck`, so that setup hooks such as `postgresqlTestHook`
  work. The base config `"0.16"` enables it for the
  local crates; the flake-parts module adds the checks with
  `crate2nix.checks.enable = true`. Without a config, there are no checks.
* [#600](https://github.com/nix-community/crate2nix/pull/600),
  [#604](https://github.com/nix-community/crate2nix/pull/604): The
  `doctests` check (`checks.doctests.enable`): the
  documentation tests of a workspace member's library in a derivation of
  its own, like `"doc"` in `runTests`. It needs crate2nix's
  `buildRustCrate`; with `tests`, both checks share one test build.
* [#601](https://github.com/nix-community/crate2nix/pull/601): The
  `clippy` check (`checks.clippy.enable`): the workspace member compiled
  once more with `clippy-driver`, against the dependencies of `build`, with
  its lints uncapped and `checks.clippy.args` (default `[ "-Dwarnings" ]`).
  A lint fails the check, never the build. It needs crate2nix's
  `buildRustCrate`, which gets the feature marker `"clippy"`. Like
  `cargo clippy`, it generates no code: it compiles the workspace member's
  library and binaries with `--emit=metadata` only (the build script and the
  dependencies are built as usual), and its output has only the `.rmeta`
  files. crate2nix's `buildRustCrate` has the new argument `checkOnly` for
  it (off by default, feature marker `"checkOnly"`). Without libraries and
  executables, the
  check leaves out the crate's hooks after compilation (`postBuild`,
  `preInstall`, `postInstall`, `preFixup` and `postFixup`, e.g. a
  `postInstall` that wraps `$out/bin/<name>`); those before compilation
  stay. With a `buildRustCrate` without `checkOnly`, the check still builds
  the member, with all its hooks.
* [#602](https://github.com/nix-community/crate2nix/pull/602):
  `test.run` in crate2nixConfig: `enable`, `inputs`, `env`, `flags`,
  `preRun` and `postRun` for all tests of a crate (`test.run."*"`), a kind
  (`test.run.<kind>."*"`, with the kinds `lib`, `bins`, `integration` and
  `doc`) or a target (`test.run.<kind>.<target>`), in the `tests` and
  `doctests` checks; the more specific setting wins. Setup hooks in
  `inputs` that run in `preCheck` and `postCheck` see the variables of
  `env`, so e.g. `env.PGDATABASE = "api_test"` makes nixpkgs'
  `postgresqlTestHook` create that database (also for the `inputs` and
  `env` of `workspaceMembers.<m>.runTests`); each test only gets the `env`
  of its target. `preRun` runs after these hooks, e.g. to load a schema. See
  [A test that needs a database][v016-a-test-that-needs-a-database].
* crate2nixConfig reports `checks` and `test.run` settings that can't apply.
  Errors: those in `crates.<key>` if the key
  matches no workspace member (when evaluating), and those in
  `crates.<member>.test.run` for a target that the member doesn't have (when
  its tests run). A warning: those in `allCrates`, `localCrates` and
  `dependencyCrates` that apply to no member, e.g.
  `dependencyCrates.checks.tests`, and those for a target of `Cargo.toml` that
  isn't in the test build, e.g. without its `required-features`. Settings with
  `enable = false` are fine anywhere. See [Validation and
  warnings][v016-validation-and-warnings].
* [#605](https://github.com/nix-community/crate2nix/pull/605): `crate2nix
  generate` writes the integration tests of workspace members (from `cargo
  metadata`) into `Cargo.nix` (`testTargets`) and the JSON output, so that
  they are known without building. The derivations stay the same.
* [#606](https://github.com/nix-community/crate2nix/pull/606):
  `workspaceMembers.<m>.runTests { kinds; targets; inputs; env; flags; … }`
  (and `rootCrate.runTests`) runs selected tests of `testBuildOnly` with the
  default runner, e.g. an integration test that needs a service, in a
  derivation of its own; with crate2nixConfig's `test.run` settings.
* `checks.clippy.tests = true` (off by default) adds the
  `clippyTests` check next to `clippy`, like `cargo clippy --tests`: the
  unit tests of the library and of the binaries and the integration tests
  compiled with `clippy-driver`, in the test graph (with the
  dev-dependencies) as the `tests` check compiles them. Lints in test code
  fail it. Without the option, all derivations stay the same. Like
  `clippy`, it generates no code: it only checks the test targets
  (`--emit=metadata`, with crate2nix's `buildRustCrate`'s `checkOnly`), so
  it doesn't link test executables, and leaves out the crate's hooks after
  compilation. The dependencies and dev-dependencies are built as usual.
  With a `buildRustCrate` without `checkOnly`, it builds the test
  executables.
* crate2nix's `buildRustCrate`: build scripts can get
  `CARGO_CFG_TARGET_HAS_ATOMIC` and `CARGO_CFG_TARGET_FEATURE` like with
  cargo, from `rustc --print cfg` for the target with the crate's
  `extraRustcOpts`. Before, they weren't set, so build scripts that read them
  saw a target without atomics or features. Opt in with the new crate
  attribute `targetCfgFromRustc = true` (e.g. in a crate override) or for all
  crates with `.override { defaultTargetCfgFromRustc = true; }` on
  `buildRustCrateForPkgs pkgs`. It is off by default, since it changes the
  derivations of all crates, and needs rustc 1.74 or later (patch
  `nix/build-rust-crate/patches/0004-target-cfg-from-rustc.patch`). See
  [Build scripts: target atomics and features][v016-build-scripts-target-atomics-and-features].
* [Issue #483](https://github.com/nix-community/crate2nix/issues/483) by [@bouk]: The generated
  `Cargo.nix` and `crate2nix-sources.nix` are formatted like
  [nixfmt](https://github.com/NixOS/nixfmt) (the
  [RFC 166](https://github.com/NixOS/rfcs/pull/166) standard Nix format)
  formats them (tested with nixfmt 1.4.0), so formatting them with nixfmt,
  e.g. by `nix fmt` or a pre-commit hook, changes nothing. The exception are
  dependencies with `cfg(...)` conditions with values of around 60 or more
  characters, which nixfmt breaks in more ways than crate2nix does.
  Regenerating an existing `Cargo.nix` reformats all of it once.

* [#561](https://github.com/nix-community/crate2nix/pull/561) (based on
  [#276](https://github.com/nix-community/crate2nix/pull/276) by [@apoelstra]):
  `generatedCargoNix` and `appliedCargoNix` take an optional
  `cargoLock` argument, a `Cargo.lock` to use instead of the one in `src`. This
  works for libraries without a checked-in `Cargo.lock` and for testing one
  source against several lock files. See
  [Using another Cargo.lock][v016-using-another-cargolock].
* [Issue #144](https://github.com/nix-community/crate2nix/issues/144) by [@nagisa] (in part):
  `runTests` also takes a list of the kinds of tests to run, like cargo's
  target selection flags and named as the kinds of crate2nixConfig's
  `test.run`: `"lib"` (`--lib`), `"bins"` (`--bins`) and `"integration"`
  (`--test '*'`), e.g. `runTests = [ "lib" "bins" ]` to run only the unit
  tests. `runTests = true` stays `[ "lib" "bins" "integration" ]`,
  `runTests = [ ]` runs no tests and unknown kinds are an evaluation error.
  The test executables in the test
  build's `tests/` are now named `<target name>-<hash>` like cargo names them,
  and the test build writes `tests.json`, which records the target name and
  kind (`lib`, `bin` or `test`) of each of them; the test runner picks the
  executables to run from it. The test builds of tested crates change, so
  expect them to be rebuilt once. See
  [Only some kinds of tests][v016-only-some-kinds-of-tests].
* [#144](https://github.com/nix-community/crate2nix/issues/144): Doctests:
  with `"doc"` in `runTests` (like cargo's `--doc`), the test runner also runs
  the doctests of the library with `rustdoc --test`, with the dependencies
  including `dev-dependencies`, features, edition and the build script's
  `--cfg`s, `OUT_DIR` and environment variables of the library's build.
  `testCrateFlags` go to the doctests via `--test-args`. Like cargo, rustdoc
  gets the `[env]` variables of `.cargo/config.toml` but not its rustflags. `doctest = false` in
  `[lib]` is honoured (the generated `Cargo.nix` records it as
  `libDoctest = false`). `runTests = true` still doesn't run doctests.
  Doctests need crate2nix's `buildRustCrate`, whose test builds get a
  `doctest` output for them with the new argument `buildDoctests` (its first
  patch, `nix/build-rust-crate/patches/0001-doctests.patch`); with
  `pkgs.buildRustCrate`, `"doc"` is an evaluation error that explains how to
  switch. Like cargo, the doctests of crates that link a native library
  link with it via the crate's library, without `-l` flags for rustdoc
  ([Issue #595](https://github.com/nix-community/crate2nix/issues/595) by [@lblasc]). See
  [Doctests][v016-doctests].
* [#482](https://github.com/nix-community/crate2nix/pull/482),
  [#607](https://github.com/nix-community/crate2nix/pull/607),
  [Issue #244](https://github.com/nix-community/crate2nix/issues/244) by [@QAston],
  [Issue #196](https://github.com/nix-community/crate2nix/issues/196) by [@doivosevic]: `rootCrate`
  and every entry of `workspaceMembers` have a `testBuildOnly` attribute that
  builds the crate's test executables with its `dev-dependencies` without
  running them, e.g. to run integration tests in a NixOS VM test. It is
  overridable like `build`, and `build.override { buildTests = true; }` gives
  the same derivation. The `test` derivation of a build with `runTests` exposes
  the same test executables as `test.testCrate`. Thank you, [@emanueljg]! See
  [Building the test binaries without running them][v016-test-binaries].
* The flake template is now the [recommended
  setup][v016-recommended-setup]: with a checked-in
  `Cargo.nix` instead of import from derivation, and with tests and clippy as checks.
* `tools.cargoNixUpToDate { src = ./.; }` is a check that a checked-in `Cargo.nix` is up to
  date. In crate2nix's flake-parts module, enable it with `upToDateCheck.enable = true;`.
* The `toolchain` options of
  [`crate2nixConfig`][v016-choosing-a-toolchain]
  build the crates with your own Rust toolchain, also when cross-compiling, e.g.
  that of a `rust-toolchain.toml` with `rust-overlay` or `fenix`. See [Recommended
  setup][v016-recommended-setup].
* The base config `"0.16"` builds with [crate2nix's
  `buildRustCrate`][v016-build-rust-crate] if `Cargo.nix` is
  generated with `--no-embed-lib`. It needs nixpkgs 26.11; older ones are an
  error that says how to use nixpkgs' `buildRustCrate` instead. If you change
  `pkgs.buildRustCrate` in an overlay, set
  `buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;` to keep using it.
* crate2nix ships its own variant of nixpkgs' `buildRustCrate`: a copy of
  nixpkgs' `pkgs/build-support/rust/build-rust-crate` from a pinned revision
  plus patches, in `nix/build-rust-crate` with a script to update it. It is a
  drop-in replacement for `pkgs.buildRustCrate` with fixes and the features
  that need changes to `buildRustCrate` (doctests, the `clippy` checks, faster
  test builds, …). It is opt-in: use
  the base config `"0.16"` (see above), or pass `buildRustCrateForPkgs = crate2nix.lib.buildRustCrateForPkgs` (or
  `crate2nix.tools.${system}.buildRustCrateForPkgs`, or `buildRustCrateForPkgs`
  of `tools.nix`) to a `Cargo.nix` or to `appliedCargoNix` (which takes the new
  argument `buildRustCrateForPkgs`). Without the base config, both use
  `pkgs.buildRustCrate` by default. The features that need crate2nix's
  `buildRustCrate` fail with a clear error without it. See
  [crate2nix's buildRustCrate][v016-build-rust-crate].
* [Issue #338](https://github.com/nix-community/crate2nix/issues/338) by [@Fuuzetsu]: Opt-in
  support for `.cargo/config.toml`: with the new `crate2nixConfig` option
  `dotCargoConfig = true`, the rustflags (`build.rustflags`,
  `target.<triple>.rustflags`, `target.'cfg(…)'.rustflags`), `[env]` and
  `[profile.*]` (merged into the cargo profiles) of the
  `.cargo/config.toml` files in the workspace root and its parent directories
  within the source are applied, read when evaluating. `dotCargoConfig` also takes the settings
  as an attribute set. JSON mode (`lib/build-from-json.nix`) takes the same option. By
  default nothing changes, but evaluating prints a warning if a
  `.cargo/config.toml` has settings that `dotCargoConfig = true` would apply:
  a future release may apply them by default, as cargo does. Set
  `dotCargoConfig = false` to silence it. The `.cargo/config.toml` of
  out-of-tree sources isn't read. See
  [.cargo/config.toml][v016-cargo-config].
* [#513](https://github.com/nix-community/crate2nix/pull/513): Opt-in
  workspace feature unification: with the new `crate2nixConfig` option
  `featureUnification = "workspace"`, the features of all workspace members are
  resolved together, so that the members share one build of each dependency
  (and their test builds another one), like cargo's
  `resolver.feature-unification = "workspace"`. The default, `"package"`, keeps
  resolving each member on its own and gives the same derivations as before. See
  [Feature unification in workspaces][v016-feature-unification].
* [#542](https://github.com/nix-community/crate2nix/pull/542),
  [#490](https://github.com/nix-community/crate2nix/pull/490),
  [#496](https://github.com/nix-community/crate2nix/pull/496): Opt-in
  forwarding of each crate's `license`, `repository`, and `homepage` from its
  `Cargo.toml` into the generated `Cargo.nix`, for consumers such as SBOM
  generators. Enable it with `crate2nix generate --crate-metadata` or
  `"crateMetadata": true` in `crate2nix-generate.json`; see
  [Generate Cargo.nix manually][v016-generating].
  Thank you, [@charludo] and [@ksil]!
* [#538](https://github.com/nix-community/crate2nix/pull/538) (based on
  [#497](https://github.com/nix-community/crate2nix/pull/497) by [@varunshahdev]):
  [`allWorkspaceMembers`][v016-builds] evaluates all members over one shared table of crate
  derivations, instead of instantiating the crates they share once per member,
  which makes evaluating large workspaces much faster. The new
  [`allWorkspaceMembers.members.<name>`][v016-builds] gives the derivation of each member,
  identical to `workspaceMembers.<name>.build`, for flakes that expose members
  separately. See
  [Building all or many workspace members][v016-builds].
* The new [`allWorkspaceMembersChecks`][v016-workspace-checks] evaluates the checks of all workspace
  members over one shared table of crate derivations, for the builds and the
  test builds (with the dev-dependencies) alike:
  [`allWorkspaceMembersChecks.checks`][v016-workspace-checks] are the same derivations as
  [`cargoNix.checks`][v016-selecting-checks], but with `featureUnification = "package"` evaluating all
  of them is several times faster for large workspaces, e.g. for
  `nix flake check`. [`allWorkspaceMembersChecks`][v016-workspace-checks] itself links them all.
  Evaluating one of them evaluates all members, so [`cargoNix.checks`][v016-selecting-checks] and
  `workspaceMembers.<name>.checks` stay as lazy as before. See
  [Checking all workspace members][v016-workspace-checks].
* The new [`allWorkspaceMembersTestBuildOnly`][v016-workspace-checks] builds the test executables of
  all workspace members (`testBuildOnly`), linked by member name, also in JSON
  mode. [`allWorkspaceMembersTestBuildOnly.members.<name>`][v016-workspace-checks] is the same
  derivation as `workspaceMembers.<name>.testBuildOnly`, evaluated over one
  shared table of crate derivations, like [`allWorkspaceMembers`][v016-builds]. See
  [Checking all workspace members][v016-workspace-checks].
* [#540](https://github.com/nix-community/crate2nix/pull/540): With
  `featureUnification = "workspace"`, the builds of all workspace members share
  their crate derivations, lazily: evaluating every
  `workspaceMembers.<name>.build` of a 300-member workspace takes 0.5 s. The
  docs recommend
  `featureUnification = "workspace"` for workspaces that are built as a whole.

* [#543](https://github.com/nix-community/crate2nix/pull/543) (based on
  [#495](https://github.com/nix-community/crate2nix/pull/495) by [@Sandvoxel]):
  Features are resolved like cargo's feature resolver "2" when the project
  uses it, which edition 2021 and later imply: build dependencies,
  proc-macros and the crates they depend on get their own features, so that
  features only needed at build time no longer leak into the target build.
  `crate2nix generate` reads the resolver from `Cargo.toml` and renders it as
  the default of the new `crate2nixConfig` option `resolverVersion`. Regenerating
  the `Cargo.nix` of such a project changes the derivations of the crates
  used in both roles with different features, and of the crates depending on
  them. The new `mergePackageFeaturesByKind` and
  `mergeWorkspaceFeaturesByKind` return the features per kind; with resolver
  "2" or later, `debugCrate`'s `mergedPackageFeatures` does, too. See
  [Feature resolver][v016-feature-resolver].
* [Issue #339](https://github.com/nix-community/crate2nix/issues/339) by [@thehabbos007]:
  Settings for every crate, e.g. `allCrates.extraRustcOpts = [ "-C"
  "debuginfo=1" ];`, with `crate2nixConfig` (see above).
* [#479](https://github.com/nix-community/crate2nix/pull/479): In both
  modes, `crates.<name>.dropDependencies = true` drops the dependencies of a
  [cargo-hakari](https://docs.rs/cargo-hakari) workspace-hack crate, so
  that members no longer depend on crates they do not use: see
  [Workspace-hack crates][v016-workspace-hack-crates].
  Thank you, [@lovesegfault], for the idea!
* [Issue #287](https://github.com/nix-community/crate2nix/issues/287) by [@bbigras] (based on
  [#405](https://github.com/nix-community/crate2nix/pull/405) by [@giodamelio]
  and [#406](https://github.com/nix-community/crate2nix/pull/406) by
  [@lelongg]): New `crate2nixConfig` options for the sources of local crates:
  `localCratesFileset` chooses the files of each local crate as a
  `lib.fileset`, given the crate's directory, name, version and enabled
  features. The default is exported as `defaultLocalCratesFileset` by
  `Cargo.nix` and `tools.nix`. `localCratesSrc` chooses the directory that
  local crates come from, e.g. `localCratesSrc = path: mySrc + path`. See
  [Filtering local sources][v016-source-filtering].
  Thank you, [@giodamelio] and [@lelongg]!
* [Issue #347](https://github.com/nix-community/crate2nix/issues/347) by [@Ten0]: Faster
  `generatedCargoNix`/`appliedCargoNix`: they clean `src` with the default
  filter for local crates, and with the new `manifestsOnly = true`, the input
  of `crate2nix generate` only contains the manifests, lock files, crate2nix
  configuration and empty placeholders for target roots and other files that
  `cargo metadata` reads. Editing a source file then doesn't generate
  `Cargo.nix` again, and the local crates are built from the original `src`
  via `localCratesSrc`. `manifestsOnly` is off by default and planned to
  become the default in a future release. See
  [Faster IFD][v016-faster-ifd-manifestsonly].
  The cleaning removes the same files from the input of `crate2nix generate`
  as from the sources of local crates, e.g. also directories named `target`
  at any depth, so `crate2nix generate` doesn't find crates in such
  directories anymore.
* [#608](https://github.com/nix-community/crate2nix/pull/608),
  [#609](https://github.com/nix-community/crate2nix/pull/609),
  [#610](https://github.com/nix-community/crate2nix/pull/610),
  [#612](https://github.com/nix-community/crate2nix/pull/612): Faster test
  builds and runs with crate2nix's `buildRustCrate`:
  * A test build for some kinds of tests (e.g. `runTests = [ "lib" ]`)
    compiles only the test executables of the selected kinds, and only what
    they need, like cargo: the library itself only for the tests of the
    binaries, the integration tests and the doctests, and the binaries for
    `CARGO_BIN_EXE_<name>` only for the integration tests. For a large
    library with binaries, `runTests = [ "lib" ]` doesn't compile the
    library and the binaries a second time. crate2nix's `buildRustCrate` has
    the new argument `testKinds` for it.
  * Such a test build compiles the integration tests in parallel, as
    `buildRustCrate` does for the binaries.
  * Running the tests (`runTests`, the `tests` and `doctests` checks,
    `workspaceMembers.<m>.runTests { … }`) doesn't need the normal build of
    the crate: like cargo, it takes the binaries from the test build, which
    builds them for `CARGO_BIN_EXE_<name>` of the integration tests. The test
    run (`.test`) of `runTests = [ "lib" ]` waits for neither the library as
    an rlib nor the binaries, as `cargo test --lib`.

  With nixpkgs' `buildRustCrate`, nothing changes.

* Docs and a sample for WebAssembly: [building crates for
  `wasm32-unknown-unknown` and making the JavaScript bindings with
  wasm-bindgen][v016-webassembly], in place of
  `wasm-pack`. The [wasm_bindgen sample](https://github.com/nix-community/crate2nix/tree/master/sample_projects/wasm_bindgen)
  runs the bindings with Node.js in the tests. Thank you, [@manveru], for
  asking in [#25](https://github.com/nix-community/crate2nix/issues/25).

#### Nested crates and source filtering

By default, `Cargo.nix` keeps [nested crates][v016-nested-crates] in the parent
crate's source. Set `baseConfig = "0.16";` or `skipNestedCrates = true;`
to exclude them. This applies only to local crates built from their own
sources, listed in `nestedCrates` in `Cargo.nix`.

##### What to check before enabling filtering

| If the parent crate… | Check for… |
| --- | --- |
| Reads files with `include_str!`, `#[path]` or a build script | Build failures with `No such file or directory` |
| Scans directories or uses `Path::exists` | Missing entries or changed results without an error |
| Embeds a directory with `include_dir!` or rust-embed | Missing files in the binary |

##### How to keep nested files

To keep the full source for one parent crate, set
`crates.<name>.skipNestedCrates = false` in [`crate2nixConfig`][v016-crate2nix-config].
To keep nested files for all crates, set `skipNestedCrates = false`.
A custom `localCratesFileset` that bypasses
`defaultLocalCratesFileset` keeps nested crates.

##### Rebuilds and storage

Enabling filtering rebuilds affected parent crates and their dependents
once. Subsequent edits to a nested crate no longer invalidate the parent
through its source. In a workspace with 599 local crates, 87 had nested
crates. Excluding duplicate sources reduced store use from 251 MiB to 168 MiB.

#### JSON mode (experimental)

[@Mic92]'s [JSON mode](https://github.com/nix-community/crate2nix/pull/443)
inspired [@kolloch]'s work on [faster Nix evaluation](#faster-nix-evaluation).
`crate2nix generate --format json` resolves features and optional dependencies
during generation and writes `Cargo.json` or the file specified with `-o`.

**Do you still need JSON mode?** Its separate builder duplicates much of
the logic in `Cargo.nix`, so fixes often need to be made twice. If JSON
mode still helps after the 0.16 improvements, please share your use case
or evaluation timings in [issue #635](https://github.com/nix-community/crate2nix/issues/635).

* [@lovesegfault] added [dev-dependencies and test builds](https://github.com/nix-community/crate2nix/pull/453).
* [@emmakloe] made test builds [share the crate graph](https://github.com/nix-community/crate2nix/pull/494).

| Aspect | Behavior |
| --- | --- |
| Builds | `lib/build-from-json.nix` uses `buildRustCrate` and applies `dotCargoConfig`. |
| Targets | Nix evaluates `cfg(…)` for the target, including `target_env`, `target_arch` and `target_has_atomic`. |
| Members | `rootCrate` and `workspaceMembers` expose `build` and `testBuildOnly`. |
| Workspace | Use [`allWorkspaceMembers`][v016-builds] or [`allWorkspaceMembersTestBuildOnly`][v016-workspace-checks]. |
| Configuration | [`crate2nixConfig`][v016-crate2nix-config] warns about unsupported options, including profiles and `test.run`. |

JSON mode supports [`dep:` features](https://github.com/nix-community/crate2nix/pull/544).
It records Git subdirectories as `path` and fetches submodules
([#549](https://github.com/nix-community/crate2nix/pull/549), fixes
[Issue #492](https://github.com/nix-community/crate2nix/issues/492) by [@Alxandr]).

Test builds share the normal crate graph. A dev-dependency that depends
on the tested member uses its normal build.

#### Cargo profiles

[Issue #140](https://github.com/nix-community/crate2nix/issues/140) by [@90-008],
[Issue #345](https://github.com/nix-community/crate2nix/issues/345) by [@Ten0],
[Issue #155](https://github.com/nix-community/crate2nix/issues/155) by [@lblasc],
[#130](https://github.com/nix-community/crate2nix/issues/130),
[#581](https://github.com/nix-community/crate2nix/issues/581): Opt-in
cargo profiles. `crate2nix generate` resolves `inherits` and records the workspace's
`[profile.*]` sections in `Cargo.nix`. Supported settings include

* **Optimization** with `opt-level`, `lto` and `codegen-units`.
* **Debugging** with `debug`, `strip`, `split-debuginfo`, `debug-assertions` and `overflow-checks`.
* **Runtime behavior** with `panic` and `rpath`.
* **Compiler flags** with Cargo's unstable `profile-rustflags` feature, contributed by [@ominit].
* **Overrides** with `package.<name>`, `package."*"` and `build-override`.

Use `cargoProfile` to select a profile, or `.build.override { cargoProfile = "dev"; }`
for a single build. Use `cargoProfiles` to change profiles from Nix.

##### Enabling profiles

| Setting | Effect |
| --- | --- |
| [`baseConfig = "0.16"`][v016-base-configs-baseconfig] | Enables profiles and Cargo defaults. |
| `applyCargoProfiles = true` | Applies profile settings. |
| `applyCargoProfiles = false` | Ignores profile settings. |

Without an explicit setting, selecting `cargoProfile`, defining `cargoProfiles`
or loading `[profile.*]` through `dotCargoConfig` enables profiles.

##### Unsupported settings

Profile settings that crate2nix doesn't apply, such as `trim-paths`
(cargo's unstable `-Z trim-paths`) or a misspelled key, are ignored with a
warning, once per setting, when profiles apply
([#581](https://github.com/nix-community/crate2nix/issues/581)).
`incremental` is ignored without one. Such settings in `build-override`
don't give the build-time crates a crate graph of their own, which only
costs evaluation time.

##### Compiler defaults

When profiles apply, only the settings that the profile sets become flags,
plus the `debug-assertions` and `overflow-checks` of `dev` or `release`
(which rustc would otherwise derive from `opt-level`); for the others,
`buildRustCrate`'s defaults stay. The new option
[`cargoProfileDefaults = true`][v016-cargoprofiledefaults]
adds cargo's defaults, to build like cargo: 16 codegen units instead of
one, `-C embed-bitcode=no` without LTO (which breaks `-C lto` added to
`extraRustcOpts`: set `lto` in the profile instead), `-C strip=debuginfo`
if no crate has debug info, and explicit `opt-level` and `debug`. A later release may apply
profiles, and possibly cargo's defaults, by default: set both options
explicitly to keep your builds as they are (or choose a
[base config][v016-base-configs-baseconfig]). See
[Cargo profiles][v016-profiles].

### Fixes

* **Git dependency hashes** now include the locked commit in the cache key for branches
  and tags, including the default branch. This fixes
  [stale hashes](https://github.com/nix-community/crate2nix/issues/439)
  reported by [@rossng] after `cargo update` or a tag change. Regeneration fetches these dependencies
  once more. Dependencies pinned with `rev` keep their keys.
* **Registry dependencies** no longer reuse Git hashes for crates with the same name and version.
* **Integration tests** were fixed by [@symphorien] for
  [`CARGO_BIN_EXE_<name>`](https://github.com/nix-community/crate2nix/pull/398).
* **macOS tests** now
  [copy debug symbols](https://github.com/nix-community/crate2nix/commit/6b07934c2a60d6ef27ef5a61967279f0d319eb1e)
  thanks to [@martinjlowm].
* **JSON mode** gives each local crate
  [its own source path](https://github.com/nix-community/crate2nix/commit/cc4f42e50af1f9760d073340e2d9f81073955bfb)
  thanks to [@vilhelmbergsoe].

* [Issue #316](https://github.com/nix-community/crate2nix/issues/316) by [@flokli]: The members
  of a workspace in an out-of-tree source, and its path dependencies, are
  built from the source in `Cargo.nix` (with `workspace_member` set to their
  directory in it), like its root crate, instead of from
  `./crate2nix-sources/<source>/<member>`, which only exists where
  `crate2nix generate` ran: the `crate2nix-sources` directory need not be
  checked in. Regenerate `Cargo.nix` to get this. `crate2nix generate` no
  longer warns that it could not find a configured source for these crates.
  The `Cargo.nix` of sources with a single crate doesn't change. In the
  JSON output (`--format json`), the members of a workspace in a `Git`
  source get its `Git` source with their `path` in it; those of a `Nix` source get no
  source, like the root crate of a `Nix` source. `crate2nix generate`
  only warns about a workspace member without a configured source if it is
  in `crate2nix-sources`, not about those of `-f ./Cargo.toml`.
* `crate2nix generate -c <dir>/crate2nix-generate.json` with sources works
  from another directory: it built `crate2nix-sources.nix` with a path
  relative to `<dir>` twice.

* [Issue #411](https://github.com/nix-community/crate2nix/issues/411) by [@reivilibre]: The
  `flake-binary` template no longer replaces `rustc` and `cargo` of nixpkgs in
  an overlay, which was an infinite recursion on Linux with newer versions of
  `rust-overlay`. It now passes the toolchain of `rust-toolchain.toml` to
  crate2nix; before, the crates were built with the `rustc` of crate2nix's
  nixpkgs instead. To fix an existing project, use the `flake.nix` of the
  [recommended setup][v016-recommended-setup], which
  the template now has, and delete `nix/rust-overlay`. The template's
  `flake.lock` is updated, and `x86_64-darwin` is gone from its `systems`, as in
  crate2nix.
* The integration tests and binaries of a proc-macro package can use the macro
  of their own package, also in the `clippy` and `clippyTests` checks.
  Before, they failed with `extern location for … does not exist: ….rlib`.
  This needs crate2nix's
  [`buildRustCrate`][v016-build-rust-crate]; nixpkgs'
  still has the bug. See
  [#651](https://github.com/nix-community/crate2nix/issues/651).
* With `featureUnification = "package"` (the default), the test build of a
  crate (`testBuildOnly`, `runTests`, `checks.tests`, or `build.override
  { runTests = true; }`) whose dev-dependency depends back on the crate now
  evaluates: the dev-dependency gets the crate without its dev-dependencies,
  as with cargo, instead of recursing infinitely. The same goes for
  `internal.builtRustCratesForRoots` with `runTests = true`, and for
  `featureUnification = "workspace"`. All other derivations are
  unchanged.
* `tools.nix`: `appliedCargoNix` passes every argument that
  `generatedCargoNix` doesn't take on to `Cargo.nix`, e.g. `rootFeatures`,
  `crate2nixConfig` or `targetFeatures`. Before, it only passed on
  `buildRustCrateForPkgs`, and failed with "unexpected argument" for the
  others.
  As before, arguments that are `null` are left out. A test checks that no
  argument of `generatedCargoNix` shadows one of `Cargo.nix`.
* [#613](https://github.com/nix-community/crate2nix/pull/613): crate2nix's
  `buildRustCrate`: unlike with nixpkgs', the `-C metadata` hash of a crate
  (also part of its library file names) doesn't depend on the order of its
  dependencies and features: like cargo, the dependencies' hashes are sorted
  (and the features sorted and deduplicated) before they are mixed in. It
  also includes what else changes the compiled library: the crate's source,
  its codegen flags (`release`, `codegenUnits`, `extraRustcOpts`,
  `extraRustcOptsForBuildRs`; not the lint flags and `capLints`), `build`,
  `edition`, `links`, its `buildInputs` and `nativeBuildInputs`, its hooks
  (`preUnpack` to `postInstall`), patches, environment variables and the
  other attributes that the crate, a crate override or crate2nixConfig sets
  (path values by their store path, not where they are). Two builds of a
  crate that differ in them, but can end up in one closure (e.g. a crates.io
  and a git copy of the same version, or a crate built for a proc-macro's
  dependencies with crate2nixConfig `buildPlatform` settings or a profile's
  `build-override` and for the target without), get different hashes and
  file names; with the same ones, rustc fails or picks the wrong library.
  Not in the hash: what comes from the package set (stdenv), which is the
  same for both copies in a native build (patch
  `nix/build-rust-crate/patches/0009-metadata-hash.patch`).
* crate2nix's `buildRustCrate`: with `useClippy = true`, the binaries (and,
  in test builds, their test executables) are compiled with `clippy-driver`
  like the library, not with `rustc` as with nixpkgs', so clippy's lints
  apply to them, too, and their findings can fail the build, e.g. with
  `-D warnings` (patch
  `nix/build-rust-crate/patches/0002-export-rustc-driver.patch`).
* crate2nix's `buildRustCrate`: like cargo, a build script's metadata
  (`cargo::metadata=KEY=VALUE`, `cargo:KEY=VALUE`) reaches the build scripts
  of its dependents as `DEP_<LINKS>_<KEY>`, named after the crate's `links`
  key. With nixpkgs', it is only named after the crate (without a `-sys`
  suffix), as `DEP_<CRATE>_<KEY>`, which differs for crates such as one named
  `foo-assets` with `links = "foo-icons"`. The new `DEP_<LINKS>_*` variables
  have the whole value without trailing whitespace, quoted so that `$`,
  quotes and backslashes arrive unchanged, and the last value of a key wins,
  like with cargo; names that aren't shell variable names (e.g. from
  `links = "glib-2.0"`) are skipped. The `DEP_<CRATE>_*` variables stay as
  they were (written in double quotes without escaping, so that the
  derivations stay those of nixpkgs), and a `DEP_<LINKS>_*` variable that
  the dependent's environment already has (e.g. set by a crate override as a
  workaround) is kept (patch
  `nix/build-rust-crate/patches/0003-dep-env-links.patch`).
* [#563](https://github.com/nix-community/crate2nix/pull/563) (based on
  [#266](https://github.com/nix-community/crate2nix/pull/266) by [@lopsided98]): Crate overrides
  set with `buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate.override {
  defaultCrateOverrides = ...; }` are now applied when cross-compiling with
  nixpkgs 25.05 or older. When cross-compiling, these nixpkgs releases pass
  `Cargo.nix` a copy of `pkgs.defaultCrateOverrides` (it is "spliced" by
  `callPackage`). `Cargo.nix` took the copy for custom overrides and passed
  it to `buildRustCrate`, in place of the user's overrides. Without custom
  overrides, crates for the build platform (build dependencies, proc-macros
  and their dependencies) now also get the crate overrides of
  `pkgs.buildPackages` instead of those of `pkgs`. The same applies to
  `lib/build-from-json.nix`. Thank you,
  [@lopsided98], for finding this and the first fix!
* [#547](https://github.com/nix-community/crate2nix/pull/547): The debugging
  helper `debug.internal.diffedDefaultPackageFeatures` (from
  `diffDefaultPackageFeatures`) works again. It read attributes that did not
  exist and so always reported no feature differences. It now compares
  crate2nix's resolved features with cargo's `resolvedDefaultFeatures`, uses
  `rootFeatures` (or the new `features` argument) instead of always
  `[ "default" ]`, and lists both sides in `differentFeatures`.
* [#430](https://github.com/nix-community/crate2nix/pull/430) by [@domenkozar]:
  `generatedCargoNix` (and the other IFD helpers of `tools.nix`) can now handle
  git dependencies whose crate uses workspace inheritance
  (`version.workspace = true`, `serde = { workspace = true, features = [...] }`,
  `lints.workspace = true`, ...), fixing
  [Issue #311](https://github.com/nix-community/crate2nix/issues/311) by [@commandodev]. Git crates are
  vendored without their workspace root, so, like `cargo vendor`, the vendored
  crate now gets a standalone `Cargo.toml` with the inherited values filled in
  from the closest workspace root (or `package.workspace`). Features are added
  to those of the workspace, `optional` comes from the member, and relative
  paths are rebased onto the crate directory.

* [#403](https://github.com/nix-community/crate2nix/pull/403) by [@sepointon]:
  Dependencies under `cfg(target_env = "...")` are selected for the target's
  actual `target_env`, as in Cargo (fixes
  [#402](https://github.com/nix-community/crate2nix/issues/402)). Before,
  `Cargo.nix` assumed `target_env = "gnu"` on every platform, e.g. also for
  musl, macOS (`""`) and WASI (`"p1"`). crate2nix takes `target_env` from
  nixpkgs' `rust.platform.env` and, with older nixpkgs that lack it, derives
  it from the platform's ABI.
* [#554](https://github.com/nix-community/crate2nix/pull/554): Crates are
  compiled with more of the environment variables that cargo sets:
  * `CARGO`, the path of the cargo binary, which build scripts and proc-macros
    such as sqlx's run (fixes
    [Issue #409](https://github.com/nix-community/crate2nix/issues/409) by [@nyarly]). It is the
    `cargo` that `buildRustCrate` uses, e.g. one from a Rust toolchain
    overlay.
  * `CARGO_CRATE_NAME` (partly addresses
    [Issue #158](https://github.com/nix-community/crate2nix/issues/158) by [@bbigras]). It is the
    library's name for all targets of a package, see
    [buildRustCrate fork & nixpkgs][v016-known-limitations].
  * `CARGO_PKG_DESCRIPTION`, with `--crate-metadata` (fixes
    [Issue #356](https://github.com/nix-community/crate2nix/issues/356) by [@bradzacher]), which
    forwards the `description` from `Cargo.toml`, too.

  JSON mode sets them, too, and with `--crate-metadata` also
  `CARGO_PKG_LICENSE`, `CARGO_PKG_REPOSITORY` and `CARGO_PKG_HOMEPAGE`.
  Quotes, backticks and `$` in the values of these variables no longer break
  the build. All
  crates' derivations change, so expect a one-time rebuild.
* [#552](https://github.com/nix-community/crate2nix/pull/552): Dependencies
  under `[target.'cfg(target_has_atomic = "64")'.dependencies]` (and the other
  widths) are enabled on platforms with atomics of that width, as in Cargo
  (fixes [Issue #469](https://github.com/nix-community/crate2nix/issues/469) by [@mathijshenquet]).
  Before, the condition was always false, which broke e.g. arkworks 0.5.
  `makeDefaultTarget` now sets `has_atomic` to the widths rustc reports for the
  platform, e.g. `[ "8" "16" "32" "64" "ptr" ]` for x86_64-linux. nixpkgs does
  not know these, so they are derived from the CPU (or, like rustc, from
  `max-atomic-width`, `target-pointer-width` and `atomic-cas` of a custom
  target spec); pass `extraTargetFlags.has_atomic` if they differ from
  `rustc --print cfg --target <target>` for your target. JSON mode
  (`lib/build-from-json.nix`) evaluates `target_has_atomic` the same way,
  but has no override.
* [#555](https://github.com/nix-community/crate2nix/pull/555): Dependencies
  under `cfg(target_arch = "x86")` are now enabled for i686 (and i386, i486,
  i586) targets: crate2nix used nixpkgs' CPU name `"i686"` where rustc says
  `"x86"`. `aarch64_be`, `mipsel` and `powerpcle` are mapped to rustc's
  `aarch64`, `mips` and `powerpc` as well. Fixes
  [#183](https://github.com/nix-community/crate2nix/issues/183).
* [#541](https://github.com/nix-community/crate2nix/pull/541): Forward the
  manifest's `readme` field, so `buildRustCrate` sets `CARGO_PKG_README` and
  build scripts that read it (e.g. rusqlite_migration's) work (fixes
  [Issue #440](https://github.com/nix-community/crate2nix/issues/440) by [@p1k0chu]). Most crates'
  derivations change, so expect a one-time rebuild.
* [#515](https://github.com/nix-community/crate2nix/pull/515): The dev shell of
  the `flake-binary` template now sets `LIBRARY_PATH`, so it can link Rust
  binaries on macOS. It no longer fails with
  `ld: library not found for -liconv`.
* [#516](https://github.com/nix-community/crate2nix/pull/516): On macOS, `cdylib`
  and `dylib` crates get their store path as install name, so binaries linked
  against them find them at runtime
  ([#116](https://github.com/nix-community/crate2nix/issues/116)).
* [#575](https://github.com/nix-community/crate2nix/pull/575): Evaluating
  a `Cargo.nix` takes fewer function calls: the feature resolution picks the
  features of a dependency out of `<dep>/<feature>` and `<dep>?/<feature>`
  with `builtins.substring` instead of `lib.hasPrefix` and `lib.removePrefix`.
  It runs for every feature of every dependency, so this matters most for
  large workspaces. The derivations are unchanged.
* [#576](https://github.com/nix-community/crate2nix/pull/576): crate2nix's
  `buildRustCrate` removes duplicates from the transitive dependencies of a
  crate (`completeDeps`, `completeBuildDeps`) with `builtins.genericClosure`
  instead of `lib.unique`, which takes quadratic time. This makes evaluating
  large crate graphs faster. The derivations are unchanged (patch
  `nix/build-rust-crate/patches/0005-unique-complete-deps.patch`).
* [#597](https://github.com/nix-community/crate2nix/pull/597): Evaluating
  a `Cargo.nix` is faster: it gets the `buildRustCrate` of a package set
  (`buildRustCrateForPkgs pkgs`) and the setup hooks that every crate gets
  once per package set instead of once per crate. Each call of crate2nix's
  `buildRustCrateForPkgs` instantiates the builder anew, and the hooks are
  derivations. For a graph of about 700 crates, this takes a quarter off the
  evaluation time with crate2nix's `buildRustCrate`, and a sixth with
  `pkgs.buildRustCrate`. The derivations are unchanged.

#### Generating from multiple manifests

[Manifest merging](https://github.com/nix-community/crate2nix/pull/637) changes
when you pass several manifests to `crate2nix generate` or specify out-of-tree
`sources` in `crate2nix-generate.json`.

##### Manifest order

Suppose `ws` depends on a member of `ext` by path. crate2nix merges `ws` first,
even with `-f ext/Cargo.toml -f ws/Cargo.toml`. Otherwise it preserves argument
order and sorts configured sources by name. The first workspace determines
the resolver, profiles and Cargo configuration directories (`dotCargoConfigDirs`).

##### Dependency versions

Each crate gets the versions from the first manifest that resolves it.
In this example, `ext` and its dependencies use `ws/Cargo.lock` where
possible. crate2nix warns if versions differ from `ext/Cargo.lock`.
This avoids incompatible types when `ws` passes values to `ext`.

##### Dependencies from later manifests

crate2nix now includes dependencies that only later manifests resolve,
along with their transitive dependencies. This includes target-specific
dev-dependencies needed by `ext`'s tests and optional dependencies such
as `log` when only one manifest enables `memchr`'s `logging` feature.

Features still come from all manifests. Added dependencies use the first
manifest's versions when compatible and allowed by their requirements.
Otherwise they keep their own versions and crate2nix warns. Affected
crates and their dependents may rebuild even for independent workspaces.

#### Git dependencies in subdirectories

[`Cargo.nix` records each Git crate's directory](https://github.com/nix-community/crate2nix/pull/634)
as `workspace_member`. JSON uses `path`. This avoids running `cargo metadata`
on every manifest and [selecting the wrong crate by name](https://github.com/nix-community/crate2nix/issues/492).
Git dependencies and their dependents rebuild once.

| Case | How `buildRustCrate` finds the crate |
| --- | --- |
| Known directory | Builds in the recorded directory. |
| Vendored source | `generatedCargoNix` records the original directory, matching `crate2nix generate`. |
| Unknown directory | Searches the repository as before. |
| An override sets `src` without setting `workspace_member` | Searches the new source with `workspace_member = null`. |

The override rule covers crate overrides and `crate2nixConfig` settings
such as `src` and `overrideBuildRustCrateArgs`. A builder without
`.override` that applies its own overrides must set `workspace_member`
itself. Use `"."` for the source root or `null` to search.

### Fixes that may break existing builds

#### Test files and snapshots

Local tests now compile with `CARGO_MANIFEST_DIR` pointing to the crate's
source in the Nix store. This lets tests find fixtures even when the build
and test directories differ, as they can on macOS.

| Use case | Path to use |
| --- | --- |
| Read fixtures | `env!("CARGO_MANIFEST_DIR")` points to the read-only source. |
| Write files | `std::env::var("CARGO_MANIFEST_DIR")` points to the writable copy at test time. |

Tests that wrote to the compile-time path could succeed on Linux when the
directories matched. Those writes now fail. To keep the previous behavior,
set `test.manifestDirInStore = false` in [`crate2nixConfig`][v016-crate2nix-config].
Only local test builds need a one-time rebuild for this change.

Tests also set `INSTA_WORKSPACE_ROOT` to the test directory and
`INSTA_UPDATE=no` unless overridden in `test.run` or `runTests`.
This keeps insta from calling `cargo metadata` or writing `.snap.new` files.

#### Conflicting test names

[`runTests`](https://github.com/nix-community/crate2nix/pull/530) now fails
when a binary and an integration test have the same name. Previously,
`buildRustCrate` wrote both executables to the same path and could silently
skip the integration test. If your binary is `foo`, rename `tests/foo.rs`
to a distinct name such as `tests/foo_integration.rs`.

#### Undeclared and implicit features

If code depends on `#[cfg(feature = "...")]`, check that the crate
declares the feature and the build enables it.

**Undeclared `default`.** Like Cargo, crate2nix now passes
`--cfg feature="default"` only if the crate declares the feature and
the build requests it. An empty `default = []` still counts. This avoids
duplicate builds when dependencies disagree on `default-features` for a
crate without a default feature. Expect a one-time rebuild of affected
crates ([#546](https://github.com/nix-community/crate2nix/pull/546),
based on [#486](https://github.com/nix-community/crate2nix/pull/486) by
[@varunshahdev], fixes [#485](https://github.com/nix-community/crate2nix/issues/485)).

**Optional dependencies.** Enabling [`dep:<name>`](https://github.com/nix-community/crate2nix/pull/539)
no longer enables a feature called `<name>`. For example, requesting
`rustls-no-provider` in reqwest 0.13 previously enabled `rustls` and
pulled in aws-lc-rs. Request the feature explicitly if you need it.

#### Target atomics in build scripts

On targets with 64-bit atomics, [`Cargo.nix`](https://github.com/nix-community/crate2nix/pull/552)
now omits dependencies gated by `cfg(not(target_has_atomic = "64"))`.
However, `pkgs.buildRustCrate` leaves `CARGO_CFG_TARGET_HAS_ATOMIC` unset.
A build script may still select code that needs an omitted dependency.
For example, wgpu-hal 30 can fail to find `portable_atomic`.

Use crate2nix's `buildRustCrate` with
[`targetCfgFromRustc`][v016-build-scripts-target-atomics-and-features].
Alternatively, export the values from `rustc --print cfg --target <target>`
in a crate override. This example is for x86_64-linux. Add `128` for
aarch64 and Darwin.

```nix
wgpu-hal = attrs: {
  preConfigure = (attrs.preConfigure or "") + ''
    export CARGO_CFG_TARGET_HAS_ATOMIC=8,16,32,64,ptr
  '';
};
```

#### Proc-macros when cross-compiling

Direct builds of [proc-macro workspace members][v016-proc-macro-workspace-members]
now use the build platform so the compiler can load them. Their tests
run there too. If the same package includes binaries, crate2nix warns
that those binaries also build for the build platform. Check their
architecture before deploying them to a cross-compilation target.

This applies to `workspaceMembers.<macro>.build`, `rootCrate.build`,
[`allWorkspaceMembers`][v016-builds], tests and checks in both Nix and JSON
mode. Direct builds and dependents now share the same macro derivation
when their features match.

Native builds can also change if the platform settings in
[`crate2nixConfig`][v016-crate2nix-config], `build-override`, `panic = "abort"`
or the features of the macro's dependencies differ between platforms.

### Documentation

[@znmz] updated the [NixOS Wiki link](https://github.com/nix-community/crate2nix/pull/476).

* [Private registries][v016-private-registries]:
  how to build crates from alternative and private registries, also ones
  that need a login, and what doesn't work yet
  ([Issue #208](https://github.com/nix-community/crate2nix/issues/208) by [@LukeMathWalker]).

### Internal

* [@jrobsonchase] moved
  [unit and integration tests into flake checks](https://github.com/nix-community/crate2nix/pull/448).
* [@JamieMagee] set up [Dependabot for flakes](https://github.com/nix-community/crate2nix/pull/463).
* [@i-am-logger] and [@domenkozar] reduced flake dependencies
  ([#451](https://github.com/nix-community/crate2nix/pull/451),
  [#435](https://github.com/nix-community/crate2nix/pull/435)).
* [@jmbaur] disabled the install phase for tests.
* [@RasmusRendal] corrected a typo in generated files.

* The `Cargo.nix` files checked into crate2nix's repository (its own and
  those of the sample projects) import crate2nix's Nix library from the
  checkout instead of embedding it.
* The generated `Cargo.nix` is smaller (by 32,000 lines, 13%, for a
  workspace of 2175 crates and 599 members) and builds the same
  derivations:
  * it passes its arguments and data to one function of crate2nix's
    library, `cargoNix` (`cargoNixLib.cargoNix`, also when the library is
    embedded), instead of repeating the glue between them in every file;
  * `workspaceMembers` is a map from name to package id, and the library
    adds the attributes of each member (`build`, `testBuildOnly`, `checks`,
    `runTests`, `testRunner`, `debug`), as for `rootCrate`;
  * a local crate is `localCrate = "/app";` instead of its `localCrate`
    and `src` attributes;
  * a dependency with only a name and a package id that are the same is
    just its name, e.g. `"serde"`.

  The public attributes are the same, and the top level of `Cargo.nix` is
  still a literal attribute set: listing its attributes (e.g. `callPackage`
  or `nix flake show`) doesn't call the library, also when a file generated
  with `--no-embed-lib` gets no or the wrong library. `internal.crates` has
  the dependencies and local sources in their full form, as before; only
  the data written in `Cargo.nix` is compact. A `Cargo.nix` generated with
  `--no-embed-lib` needs a library with `cargoNix`.
* [#633](https://github.com/nix-community/crate2nix/pull/633): `Cargo.nix`
  lists `devDependencies` only for the root crate and the workspace members,
  like the JSON output. Cargo resolves dev-dependencies only for
  them, so for other crates the list only held dev-dependencies that are also
  normal or build dependencies of the crate (in a workspace of 2175 crates,
  359 entries on 244 crates, none of them dev-only). The crates in
  `Cargo.nix` and the derivations of `rootCrate`, `workspaceMembers`,
  `checks` and `allWorkspaceMembers*` are unchanged.
  `internal.crates.<id>.devDependencies` is no longer set for crates that
  aren't workspace members, so the test build of such a crate through
  `internal` (e.g. `internal.buildRustCrateWithFeatures { buildTests = true;
  }`) no longer gets those duplicates.
* [#632](https://github.com/nix-community/crate2nix/pull/632): `Cargo.nix`
  leaves out `libName` if it is the crate name with `-` replaced by `_`, the
  name cargo gives a library by default, like the JSON output
  (`--format json`). This drops it for most crates with a `-` in their name (1422
  of 1433 in a workspace of 2175 crates), so `internal.crates.<id>.libName`
  is now mostly unset: only crates whose library has another name, and crates
  without a library and with a `-` in their name, have it. crate2nix's
  library passes the default name to `buildRustCrate`, so the derivations are
  unchanged.
* [#582](https://github.com/nix-community/crate2nix/pull/582) by [@ominit]: Use
  `stdenv.hostPlatform.isLinux`/`isDarwin` instead of the deprecated
  `stdenv.isLinux`/`isDarwin`, which printed evaluation warnings.
* [#522](https://github.com/nix-community/crate2nix/pull/522): crate2nix renders
  `Cargo.nix` with tera 2 instead of tera 1. It generates the same `Cargo.nix`
  as before. Errors while rendering a template are now reported with file, line
  and column instead of a debug dump.

[@90-008]: https://github.com/90-008
[@Alxandr]: https://github.com/Alxandr
[@apoelstra]: https://github.com/apoelstra
[@bbigras]: https://github.com/bbigras
[@bouk]: https://github.com/bouk
[@bradzacher]: https://github.com/bradzacher
[@charludo]: https://github.com/charludo
[@commandodev]: https://github.com/commandodev
[@doivosevic]: https://github.com/doivosevic
[@domenkozar]: https://github.com/domenkozar
[@edef1c]: https://github.com/edef1c
[@emanueljg]: https://github.com/emanueljg
[@emmakloe]: https://github.com/emmakloe
[@flokli]: https://github.com/flokli
[@Fuuzetsu]: https://github.com/Fuuzetsu
[@giodamelio]: https://github.com/giodamelio
[@i-am-logger]: https://github.com/i-am-logger
[@jalil-salame]: https://github.com/jalil-salame
[@JamieMagee]: https://github.com/JamieMagee
[@jmbaur]: https://github.com/jmbaur
[@jrobsonchase]: https://github.com/jrobsonchase
[@kolloch]: https://github.com/kolloch
[@Kranzes]: https://github.com/Kranzes
[@ksil]: https://github.com/ksil
[@lblasc]: https://github.com/lblasc
[@lelongg]: https://github.com/lelongg
[@lopsided98]: https://github.com/lopsided98
[@lovesegfault]: https://github.com/lovesegfault
[@LukeMathWalker]: https://github.com/LukeMathWalker
[@manveru]: https://github.com/manveru
[@martinjlowm]: https://github.com/martinjlowm
[@mathijshenquet]: https://github.com/mathijshenquet
[@Mic92]: https://github.com/Mic92
[@nagisa]: https://github.com/nagisa
[@nyarly]: https://github.com/nyarly
[@ominit]: https://github.com/ominit
[@p1k0chu]: https://github.com/p1k0chu
[@QAston]: https://github.com/QAston
[@RasmusRendal]: https://github.com/RasmusRendal
[@reivilibre]: https://github.com/reivilibre
[@Robotcell]: https://github.com/Robotcell
[@rossng]: https://github.com/rossng
[@Sandvoxel]: https://github.com/Sandvoxel
[@sepointon]: https://github.com/sepointon
[@symphorien]: https://github.com/symphorien
[@Ten0]: https://github.com/Ten0
[@thehabbos007]: https://github.com/thehabbos007
[@varunshahdev]: https://github.com/varunshahdev
[@vilhelmbergsoe]: https://github.com/vilhelmbergsoe
[@znmz]: https://github.com/nix-community/crate2nix/pull/476

## 0.15.0 (2026-01-28)

### New features

* [#366](https://github.com/nix-community/crate2nix/pull/366): Support for private registries. Thank you, @P-E-Meunier!
* [#390](https://github.com/nix-community/crate2nix/pull/390): Allow selected toolchain in `generatedCargoNix`.
  Thank you, @bengsparks!
* [#416](https://github.com/nix-community/crate2nix/pull/416): Add `extraTargetFlags` parameter for custom cfg conditions.

### Fixes

* [#357](https://github.com/nix-community/crate2nix/pull/357): Use `mkDerivation` with `src` instead of
  `runCommand` for test derivation.
* [#372](https://github.com/nix-community/crate2nix/pull/372): Fix build-dependencies resolution when
  cross-compiling. Thank you, @pnmadelaine!
* [#375](https://github.com/nix-community/crate2nix/pull/375): Fix cargo tests and clippy warnings. Thank you, @pnmadelaine!
* [#388](https://github.com/nix-community/crate2nix/pull/388): Respect `fetchurl` passed via top-level
  Cargo.nix. Thank you, @weihanglo!
* [#391](https://github.com/nix-community/crate2nix/pull/391): Fix incorrect resolution of aliased git
  dependencies when multiple versions of the same package are referenced. Thank you, @hallettj!
* [#407](https://github.com/nix-community/crate2nix/pull/407): Inherit the main crate's `meta` when building
  with tests. Thank you, @jrobsonchase!
* Fix parsing checksums from v1 manifests with latest cargo. Thank you, @hallettj!
* [#394](https://github.com/nix-community/crate2nix/pull/394): Fix handling of git dependencies with
  wildcard workspace members and subcrates in nested directories. Thank you, @Pacman99!

### Documentation

* [#359](https://github.com/nix-community/crate2nix/issues/359): Document using `rust-overlay`.
* [#417](https://github.com/nix-community/crate2nix/pull/417): Document custom toolchains. Thank you, @qknight!

### Internal

* [#414](https://github.com/nix-community/crate2nix/pull/414): Update flake inputs. Thank you, @jrobsonchase!

## 0.14.x - 0.14.1 (2024-06-30)

Maintenance release with cross-compilation fixes, documentation improvements and removal of old workarounds.

* [#352](https://github.com/nix-community/crate2nix/pull/352):
  * `rust.lib` -> `stdenv.hostPlatform.rust`
  * Always filter `src` using `filterSource`
  * Get rid of `dontStrip` for Darwin as it's no longer needed
  * Remove no longer needed `unsafeDiscardStringContext` workaround

* [#351](https://github.com/nix-community/crate2nix/pull/351): Set `--extra-experimental-features flakes` in `regenerate_cargo_nix.sh`.

* [#350](https://github.com/nix-community/crate2nix/pull/350): Document `targetFeatures` better.

## 0.13.x - 0.14.0 (2024-04-11)

[340](https://github.com/nix-community/crate2nix/issues/340) make `crate2nix` compatible
with the lock file changes from rust 1.77.x.

[Move sources into /build/sources](https://github.com/nix-community/crate2nix/commit/15656bb6cb15f55ee3344bf4362e6489feb93db6)
to maximize compatibility.

## 0.12.x - 0.13.0

The usual internal version updates but there is more!

### Documentation as Github Page

The old README.md had become very long and hard to navigate.
Check out the new and shiny page at [https://nix-community.github.io/crate2nix/](https://nix-community.github.io/crate2nix/)!

* Create new [Github Page](https://nix-community.github.io/crate2nix/). [@kolloch](https://github.com/kolloch/)
* Move most of the old content there. [@kolloch](https://github.com/kolloch/)

### Export `tools` as flake attribute

Do you like to use [import from derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation)
so that you do not have to regenerate `Cargo.nix` on every dependency change?

The related convenience functions are now also available via the flake attribute "tools":

```nix
# ...
      perSystem = { system, pkgs, lib, inputs', ... }:
        let
          cargoNix = inputs.crate2nix.tools.${system}.appliedCargoNix {
            name = "rustnix";
            src = ./.;
          };
        in
        rec {
          packages.default = cargoNix.rootCrate.build;
        };
# ...
```

Check out the [documentation](https://nix-community.github.io/crate2nix/20_generating/20_auto_generating/).

### Flakify the crate2nix build itself

Convert the pre-flake infrastructure step-by step to [nix flakes](https://nix.dev/concepts/flakes.html),
while attempting to preserve compatibility for non-flake users.

This is more of an internal change and should not affect the usage of crate2nix yet but a more
flake friendly interface is planned.

* Convert flake.nix to [flake.parts](https://flake.parts). [@kolloch](https://github.com/kolloch/)
* Use [devshell](https://github.com/numtide/devshell) for devShell. [@kolloch](https://github.com/kolloch/)
* Provide `shell.nix` via [flake-compat](https://github.com/edolstra/flake-compat). [@kolloch](https://github.com/kolloch/)
* Provide an "old-school" `pkgs.callPackage`-compatible `default.nix` for the `crate2nix` binary. [@kolloch](https://github.com/kolloch/)

Tests and some utilities are still working flake-less but use the flake inputs by default.

## 0.11.x - 0.12.0

* [Cross compilation fixes](https://github.com/nix-community/crate2nix/pull/309). Thank you, @flokli!
* Propagate crate links attribute. Thank you, @lblasc!
* Determine target vendor via nixpkgs function. Thank you, @jordanisaacs!
* Initial flake.nix for crate2nix. Thank you, @vleni!

## 0.10.x - 0.11.0

### Support `foo?/bar` feature selections

[Conditional features](https://doc.rust-lang.org/cargo/reference/features.html#dependency-features)
are now supported. The feature selection `foo?/bar` will only enable the `bar` feature of the `foo`
dependency if that dependency would be enabled anyway (non-optional, or enabled by a different feature selection).

### Remove `buildRustCrate` parameter

This was previously deprecated.

### Restore `callPackage` not raw `import` as the recommended method

With `buildRustCrate` removed, this is now possible without running into
issues.

### Finish renamed dependency support

Previously only renamed `dependencies` and `build-dependencies` worked.
Now renamed `dev-dependencies` work also.

Thank you @Fuuzetsu!

### Better cross and platform-specific compilation support

* Rust-style rather than Nixpkgs-style configs are used for `[target."some-config"]` conditional Cargo sections.

* The nixpkgs Rust "lib" is used to implement the above and deduplicate other `cfg` reosolution.

* Support custom `cfg(target_family = "whatever")` dependencies.

### Fix IFD support library (`tools.nix`) for Nixpkkgs 22.11

* See the comment inside there for details.

## 0.9.x - 0.10.0

Help needed! I don't have the resources to meaningfully advance this project. Thank
you for all the valuable contributions but I'd appreciate a co-maintainer who
is motivated to put in some time into reviewing PRs, updating docs, fixing bugs, ..

Warning: This release does not work on Mac OS with a recent `nixpkgs`. Help wanted.
Warning: the `buildRustCrate` argument will be removed soon.

### New "calling convention"

The recommended convention to use `Cargo.nix` files generated by `crate2nix` has
changed. Instead of `callPackage` you know should use import:

```nix
let cargo_nix = import ./Cargo.nix { inherit pkgs; };
in cargo_nix.workspaceMembers."${your_crate_name}".build
```

The reason is that the deprecated `buildRustPackage` argument gets automatically
supplied from `pkgs.buildRustPackage` by `pkgs.callPackage`. This causes problems
when cross compiling.

This was debugged by @symphorien, thank you!

### New: Enable optional create feature if sub feature was enabled

Enable a feature with the same name of an optional dependency, if the optional
dependency is indirectly enabled by enabling one of its features.

This mimicks the behavior of Cargo which is explained in [this
note](https://doc.rust-lang.org/nightly/cargo/reference/features.html#dependency-features).

Thank you @pandaman64!

This fixes the following isues:

* [#146](https://github.com/kolloch/crate2nix/issues/146)
  Features fail to contain optional dependencies that got enabled indirectly
* [#182](https://github.com/kolloch/crate2nix/issues/182)
  Can't build crate with dependency num 0.4.0

### New: Customize test commands

Want to customize your test execution? Use the `testPreRun` and `testPostRun`
crate attributes (next to `runTests`, see
[Rust tests](/crate2nix/37_testing/20_tests/)). `crate2nix` executes the
bash snippets in `testPreRun` and `testPostRun` directly before and after the
actual test command, and in the same shell. Some example use-cases include:

* Setting some environment variable that is needed for the test.

* Setting (and then unsetting) the bash `set +e` option to not fail the
  derivation build even if a test fails. This is quite useful if your tests are
  not flaky and you want to cache failures.

Thank you @Fuuzetsu!

## 0.8.x - 0.9.0

Help needed! I don't have the resources to meaningfully advance this project. Thank
you for all the valuable contributions but I'd appreciate a co-maintainer who
is motivated to put in some time into reviewing PRs, updating docs, fixing bugs, ..

### Breaking changes

* Remove long deprecated `root_crate` and `workspace_members` aliases in the generated
  `Cargo.nix` files.

### Enhancements

* [Issue #83](https://github.com/kolloch/crate2nix/issues/83) Supporting depending
  on different versions of the same crate!
* Some strides towards cross-compilation support. Docs missing and would be
  appreciated! Thanks, @Ericson2314, @lopsided98!
* [Experimental out-of-tree support](/crate2nix/40_external_sources/20_generating_for_fetched_sources/) — with no time
  to work further on it :(

### Under the hood

* Test execution is now closer to what `cargo test` does. Thank you, @symphorien!
* Better `direnv` support in the source. Thanks, @Mic92!
* Better support for upcoming nix 3.0. Thanks, @balsoft!
* tests: avoid building two versions of the same crate. Thanks, @andir!
* Remove usages of deprecated `stdenv.lib`. Thanks, @cole-h!

## 0.7.x - 0.8.0

Organizational: @andir is now an additional official maintainer of `crate2nix`.
Welcome!

Breaking change:

* If you are building crates with git dependencies, you will now need to update
  to a recent version of `nixpkgs-unstable`. On the upside, crates in sub
  directories of git repositories will now work!

New features:

* [Issue #53](https://github.com/kolloch/crate2nix/issues/53): Search for
  matching Cargo.toml for git dependencies.
* Running tests is now documented in the README.
* Add `testInputs` to test execution. This allows users to add `buildInputs` to
  the test execution. This might be required as during test execution external
  programs will be called on generated output or in cases where the rust
  application is just a wrapper around some other tool (in some way or another).
* [Issue #47](https://github.com/kolloch/crate2nix/issues/47) Shorter package
  IDs: Use the crate name or the crate name together with the version as package
  ID if that is unique. That shortens the generated files, makes them more
  readable and also strips local paths from the package IDs in most cases. The
  last point means that you do not have an unncessary diff in you generated
  Cargo.nix because someone else was regenerating it.

Under the hood:

* Trimmed down the dependency tree of `crate2nix` itself by disabling some
  features.
* At least some smoke tests for debug functionality.

If you are interested in hacking on `crate2nix` and `buildRustCrate`: There are
now some convenience flags for the `./run_tests.sh` script for offline mode and
running the tests against your own modified version of `nixpkgs`. Check out the
README section "Hacking on `buildRustCrate` in nixpkgs".

## 0.6.x - 0.7.1

New features and improvements:

* Use hashes from Cargo.lock instead of prefetching when available. This should
  work for any crates.io dependency. :)
* Follow up to [Issue #22](https://github.com/kolloch/crate2nix/issues/22) (and
  others) - Handling of "renamed crates". Thanks a lot,@andir!
* Support for multiple binaries from the same crate. Thank you, @kristoff3r!
* [Issue #34](https://github.com/kolloch/crate2nix/issues/34) - Support for git
  prefetching so that repositories with sub modules now work.
  Thank you, @cpcloud!
* [Issue #65](https://github.com/kolloch/crate2nix/issues/65) - Reexpose
  feature selection parameters from `cargo metadata`. This allows to include
  dependencies in the generated build file which are not used for the default
  features. Or to exclude dependencies for features that you do not care about.
* [Issue #67](https://github.com/kolloch/crate2nix/issues/67) - Support for
  additional lib types - in particular, `cdylib`. Thank you, @andir!
  Write a rust library that is used from C code :)
* [Issue #18](https://github.com/kolloch/crate2nix/issues/18) - Optional crate
  unavailable
  Allows building packages that have multiple versions of the same dependency (with different
  targets). In particular the flate2 package now builds.
  Thank you, @cchalmers!
* [Issue #37](https://github.com/kolloch/crate2nix/issues/37) - Conditional
  target expressions for dependencies can now
  also depend on features. Thank you, @cpcloud!
* [Issue #42](https://github.com/kolloch/crate2nix/issues/42) - Some efficiency
  improvements to prevent stack overflows for projects with
  huge dependency trees. Thank you, @jamii!
      * [Issue #90](https://github.com/kolloch/crate2nix/issues/90) There is a follow
        up to this: @nagisa was seeing super-linear instantiation counts and provided
        a flamegraph. @andir proposed a
        [likely fix in nixpkgs](https://github.com/NixOS/nixpkgs/pull/79816).
        Thank you!
* Add fuchsia as an unsupported target (ef945396fcb700322b5b5f497a5d243950ed2513 ).
  Thank you, @jamii!
* [Issue #94](https://github.com/kolloch/crate2nix/issues/94): The `defaultCrateOverrides`
  argument to the build file has finally the desired effect again.
* [#75](https://github.com/kolloch/crate2nix/issues/75): Cleanly separate
  internal API by `internal.` attribute path element. Formally, this is no
  breaking change if it only effects private API but still. I will mitigate by
  allowing the old paths for a release and issue a warning.

Thank you to everyone who contributed with awesomely detailed issues, PRs or
otherwise. You are amazing! Please let me know if I forgot something or forgot
to give someone appropriate credit.

For contributors:

* `./run_tests.sh` now makes it easier to prepare your pull requests for review.
* Build artifacts for linux are now properly pushed to
  [eigenvalue.cachix.org](https://eigenvalue.cachix.org/). Adding that cache with cachix will speed
  up your installations and builds. And it speeds up our CI builds via github actions. Shout out to
  @domenkozar and other cachix contributors.
* @alyssais contributed some fixes to the developer scripts, thank you!

Experimental and still undocumented:

* `cargo test`-like test running support! Thank you very much for your great work, @andir!

Heads up! Feel free to discuss these planned changes in future releases with me:

* [#77](https://github.com/kolloch/crate2nix/issues/77): New/better override behavior that
  also allows overriding `buildRustCrate` more easily.
* [#82](https://github.com/kolloch/crate2nix/issues/82): Use a new file name for
  `crate-hashes.json` every time to prevent merge issues.
* [#102](https://github.com/kolloch/crate2nix/issues/102): Convenient support for out-of-tree sources
  (e.g. for nixpkgs)

## 0.6.0 - 0.6.1

Backported escaping fix for target expressions.

## 0.5.1 - 0.6.0

* [Issue #22](https://github.com/kolloch/crate2nix/issues/22) - Support renamed
  crates. Fixed in `buildRustCrate` in nixpkgs and in
  `crate2nix` by PR #24 @danieldk, thanks a lot!
  This is especially awesome because the popular `rand` crate recently made
  use of the "renamed crates" feature and therefore could not be build by
  `buildRustCrate`/`crate2nix` anymore.
* [Issue #15](https://github.com/kolloch/crate2nix/issues/15) - Support
  "overrideCrates" argument for modifying the derivation for
  a crate by name. Common use case, adding additional buildInputs. NixOS comes
  with `[defaultCrateOverrides](https://github.com/NixOS/nixpkgs/blob/master/pkgs/build-support/rust/default-crate-overrides.nix)`
  for some common packages already. This is what I use in `default.nix` of `crate2nix`
  to add a conditional dependency under Mac OS:

  ```nix
     cargo_nix.rootCrate.build.override {
        crateOverrides = defaultCrateOverrides // {
          cssparser-macros = attrs: {
            buildInputs = stdenv.lib.optionals stdenv.isDarwin [darwin.apple_sdk.frameworks.Security]; };
        };
      };
   ```

   Many thanks to @Profpatsch for pointing to the problem and analyzing it.
* [Issue #43](https://github.com/kolloch/crate2nix/issues/43) - Support
  conditional dependencies using "test" configuration:

  ```toml
  [target.'cfg(test)'.dependencies]
  tracing = { version = "0.1.5", features = ["log"] }
  ```

  When building with `crate2nix`, dependencies will not lead to an error anymore and
  will simply be ignored (since we do not have test support yet). Thanks to
  @andir for the nice minimal example!

Infrastructure:

* I moved the integration tests to tests.nix, they were in rust code before.
* I also now build every push with github actions,
  and cachix/cachix-action. A suggestion from @vbrandl in #44. Unfortunately,
  the rust crates are not cached yet, I think, because they are not in the closure
  of the result. The cachix caches is called "eigenvalue" for now (I might change
  that in the future).

## 0.5.0 - 0.5.1

Don't use ´Cargo.toml´ but ´Cargo.nix´ as default output! Thank you, @tilpner!

## 0.4.0 - 0.5.0

### Upgrading

* The default output file changed to "./Cargo.toml". Specify "-o ./default.nix" explicitly to retain the old default.

### Resolved issues

* [Issue #10](https://github.com/kolloch/crate2nix/issues/10) - Changing default
  for `-n`/`--nixpkgs-path` to `"<nixpkgs>"` so that it works by default on
  NixOS AND Mac OS.
* [Issue #11](https://github.com/kolloch/crate2nix/issues/11) - Adding optional
  dependencies if any of their features is enabled.
* [Issue #14](https://github.com/kolloch/crate2nix/issues/14) - Only overwrite
  output if explicitly specified as output file.

## 0.3.1 - 0.4.0

### Upgrading

Please change references to `root_crate` to `rootCrate.build` and references to `workspace_members.${crateName}`
to `workspaceMembers.${crateName}.build`. The camel case attribute names are in line with the nixos style guide.
The `.build` suffix allows future versions of `crate2nix` to add other convenient features such as source tarball
packages, docker image derivations, ... The old aliases still work but are deprecated.

### Dynamic feature resolution

The enabled features for a crate now are resolved at build time! That means you can easily override them:

1. There is a "rootFeatures" argument to the generated build file which you can override when calling
   it from the command line:

      ```bash
      nix build -f ....nix --arg rootFeatures '["default" "other"]' rootCrate.build
      ```

2. Or when importing the build file with "callPackage":

      ```nix
      let cargo_nix = callPackage ./Cargo.nix { rootFeatures = ["default" "other"]; };
          crate2nix = cargo_nix.rootCrate.build;
      in ...;
      ```

3. Or by overriding them on the rootCrate or workspaceMembers:

      ```nix
      let cargo_nix = callPackage ./Cargo.nix {};
          crate2nix = cargo_nix.rootCrate.build.override { features = ["default" "other"]; };
      in ...;
      ```

### Internal: nix test runner

For this release, I needed substantial amount of nix code so I created some nix unit tests. They are invoked by
`cargo test` like all other tests and live in
[./templates/nix/crate2nix/tests](https://github.com/nix-community/crate2nix/tree/master/crate2nix/templates/nix/crate2nix/tests)
directory.

### Feedback: What is needed for a 1.0 release?

I would really appreciate your thoughts. Please add comments to issue
[#8](https://github.com/kolloch/crate2nix/issues/8).

## 0.3.0 - 0.3.1

### Bugfixes

* Issue [#5](https://github.com/kolloch/crate2nix/issues/5): Support `libPath` for proc-macro crates.

Thank you @nuxeh for reporting this bug! Again :)

## 0.2.1 - 0.3.0

### Bugfixes

* Issue [#4](https://github.com/kolloch/crate2nix/issues/4): Support for `libName` != `crateName`.

Thank you @nuxeh for reporting this bug!

### Support for dependencies with git sources

Example:

```toml
[dependencies]
"crate2nix" = { git = "https://github.com/kolloch/crate2nix" }
```

## 0.2.0 - 0.2.1

* Added comments to the generated nix build file to indicate which attributes are public and unlikely to change.

## 0.1.0 - 0.2.0

### Bugfixes

* While the command line help said that the "crate hashes" would be stored in a file called "crate-hashes.json", it
  actually used the file "crate_hashes.json" by default. This release uses the documented name which means that
  after the update `nix-prefetch-url` might run again.
* Issue [#3](https://github.com/kolloch/crate2nix/issues/3): Do not depend on local channel configuration for shell
  anymore. Instead, we use a recent nixos-unstable because we still need a fix that's not in stable.

### Workspace Support

If `crate2nix` is applied to a workspace, the resulting nix-file will contain a top-level "workspace_members" attribute
set that refers the corresponding top-level crate derivations by name.

### Target-specific dependencies

"cfg(...)" expressions and target triplets such as "i686-pc-windows-gnu" are compiled into nix expressions. Support
should be reasonable but incomplete because e.g. it does not work for processor features. Please let me know if this
causes problems for you!

## 0.1.0

Initial public release.
