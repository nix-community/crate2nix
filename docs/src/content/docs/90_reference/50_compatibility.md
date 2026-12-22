---
title: Compatibility and migration
description: How crate2nixConfig relates to crate overrides, build.override, JSON mode and crateConfig.
---

These ways to configure builds in 0.15 keep working unchanged:

* `build.override { features; crateOverrides; runTests = true|false;
  testCrateFlags; testInputs; testPreRun; testPostRun; }`;
* the `defaultCrateOverrides` argument of `Cargo.nix`.

They are not deprecated, but prefer `crate2nixConfig` for the settings of a project.
`build.override` stays the way to

* build one workspace member with its own features (`rootFeatures` applies to all
  members), or a second time with another profile,
* get "build and test in one derivation", with `runTests = true` and `testInputs`
  etc.

## JSON mode

**JSON mode is experimental.** If you use it, please share your use case
or evaluation timings in [issue #635](https://github.com/nix-community/crate2nix/issues/635).

`lib/build-from-json.nix` takes `crate2nixConfig` and
`crate2nixConfigFile ? src + "/crate2nix-config.nix"` and evaluates them
with the same library, as similarly as feasible:

* The same layers, merging, validation, `baseConfig` and inspection
  (`crate2nixConfig`, `crate2nixConfigCrates`, `crate2nixConfigLayers`).
* `dotCargoConfig` and `skipNestedCrates` apply, and its arguments
  `buildRustCrateForPkgs` and `defaultCrateOverrides` are options, too. The
  other settings of the whole build (features, profiles, target flags, sources)
  don't apply, as cargo resolved the features when generating the JSON and JSON
  mode has no profiles: setting them warns (except `featureUnification =
  "metadata"`, which is what JSON mode does).
* There are no [checks](/crate2nix/30_building/30_flakes/#checks-in-a-flake) and no `runTests`, only
  `testBuildOnly`: the `checks` and `test.run` settings are ignored. Setting
  them in any layer warns, also in a module shared with `Cargo.nix`, e.g.
  `JSON mode ignores these crate2nixConfig options: localCrates.checks.clippy`.
  A block with `enable = false` doesn't warn, as JSON mode runs no checks and
  no tests anyway.
* Workspace members have the [API docs](/crate2nix/30_building/50_api_docs/)
  `doc` and `docWithDependencies`, and the workspace `allWorkspaceMembersDoc`,
  with the `doc` options, but always with the features of `build`:
  `doc.features` is ignored, with a warning.
* [`devInputs`](/crate2nix/30_building/60_dev_shell/) and
  `allWorkspaceMembersDevInputs` are the same.
* There is no [`rustProjectJson`](/crate2nix/30_building/70_rust_analyzer/) for
  rust-analyzer. Setting the options in `rustProject` warns.
* **Base configs have JSON variants**: in JSON mode, a base config leaves
  out what JSON mode can't apply. `"0.16"` sets `dotCargoConfig`, `skipNestedCrates`,
  `localCrates.capLints` and `localCrates.lints`, but neither the profile
  settings nor `featureUnification`, since cargo resolves the features of the
  JSON for the whole workspace anyway, nor `checks.tests`, so it doesn't cause
  a warning. (An internal option,
  `format = "json"`, tells the base configs where they are used; the
  settings are wrapped in `lib.mkIf`, so that the names don't depend on the
  config.)
* `buildPlatform` applies to the crates of its build-platform graph, which
  JSON mode already builds separately, and `targetPlatform` to all other crates.
* `test.build` applies only to the tested workspace member: JSON mode takes
  every dependency of a test build from its one shared graph (in `Cargo.nix`,
  it applies to every crate of the test graph).
* Unless a module sets them, the options that don't apply read as `Cargo.nix`'s
  defaults (`resolverVersion` as `"2"`), so that modules shared with `Cargo.nix`
  can read them.

## `crateConfig` and `crate-config.nix`

crate2nix 0.9 to 0.15 accepted a `crateConfig` argument and ignored it. Since
0.16, passing it is an error. Development versions before 0.16 gave it a meaning
and read a `crate-config.nix`, which isn't read any more. The equivalents:

| `crateConfig`                                               | `crate2nixConfig`                                                                  |
| :---------------------------------------------------------- | :--------------------------------------------------------------------------------- |
| `{ extraRustcOpts = [ … ]; }` (also the other lists)        | `allCrates.extraRustcOpts = [ … ];`                                                |
| `attrs: lib.optionalAttrs (attrs.crateName == "foo") { … }` | `crates.foo = { … };`                                                              |
| settings for your own crates only                           | `localCrates = { … };`                                                             |
| `codegenUnits = 16;`                                        | `cargoProfiles.<profile>.codegen-units = 16;`, in each profile used                |
| a workspace-hack stub (`dependencies = [ ];` …)             | `crates.workspace-hack.dropDependencies = true;`                                   |
| any other `buildRustCrate` argument                         | `allCrates.overrideBuildRustCrateArgs = attrs: { … };`                             |
| `crate-config.nix` next to `Cargo.nix`                      | `crate2nix-config.nix` with a module, e.g. `{ pkgs, ... }: { allCrates = { … }; }` |

## `defaultCrateOverrides`

`pkgs.defaultCrateOverrides` (or your own) still apply, after the config inside
`buildRustCrate`, see [Merging](/crate2nix/90_reference/40_crate2nix_config_semantics/#merging).

## Migrating

| Before                                                                                                                          | After                                                              |
| :------------------------------------------------------------------------------------------------------------------------------ | :----------------------------------------------------------------- |
| `defaultCrateOverrides = pkgs.defaultCrateOverrides // { foo = attrs: { buildInputs = [ pkgs.openssl ]; }; }`                   | `crates.foo.buildInputs = [ pkgs.openssl ];`                       |
| `foo = attrs: { extraRustcOpts = attrs.extraRustcOpts ++ [ "x" ]; }`                                                            | `crates.foo.extraRustcOpts = [ "x" ];`                             |
| `crateConfig = { extraRustcOpts = [ "x" ]; }`                                                                                   | `allCrates.extraRustcOpts = [ "x" ];`                              |
| `crateConfig = crate: lib.optionalAttrs (crate.crateName == "workspace-hack") { dependencies = [ ]; buildDependencies = [ ]; }` | `crates.workspace-hack.dropDependencies = true;`                   |
| `build.override { runTests = true; testInputs = [ pkgs.jq ]; }`                                                                 | `crates.<m>.test.run."*".inputs = [ pkgs.jq ];` and `checks.tests` |
| second `Cargo.nix` import with test overrides                                                                                   | `crates.<m>.test.build.src = …;`                                   |
| `useClippy = true` in a crate override (ignored)                                                                                | `crates.<m>.checks.clippy.enable = true;`                          |
| `build.override { features = [ "sqlite" ]; }`                                                                                   | `rootFeatures = [ "sqlite" ];`                                     |
| `build.override { cargoProfile = "dev"; }`                                                                                      | `cargoProfile = "dev";`                                            |
