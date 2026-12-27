---
title: crate2nixConfig semantics
description: How the layers and options of crate2nixConfig merge, are evaluated and validated.
---

How the options of [crate2nixConfig](/crate2nix/30_building/20_crate2nix_config/)
combine, how they are evaluated and checked. The
[option reference](/crate2nix/90_reference/30_options/) describes each option.

## Options overview

This overview shows how the settings of several layers combine; the
[option reference](/crate2nix/90_reference/30_options/) has the details of each option.

Every **layer** (`allCrates`, `localCrates`, `dependencyCrates`, `crates.<key>`) has the same
build options, plus `buildPlatform`, `targetPlatform`, `test` and `checks`:

| Option                                                                  | Type                                                         | Combined                                                     |
| :---------------------------------------------------------------------- | :----------------------------------------------------------- | :----------------------------------------------------------- |
| `extraRustcOpts`                                                        | list of strings                                              | appended                                                     |
| `extraRustcOptsForBuildRs`                                              | list of strings                                              | appended                                                     |
| `extraLinkFlags`                                                        | list of strings                                              | appended                                                     |
| `buildInputs`                                                           | list of packages                                             | appended                                                     |
| `nativeBuildInputs`                                                     | list of packages                                             | appended                                                     |
| `propagatedBuildInputs`                                                 | list of packages                                             | appended                                                     |
| `patches`                                                               | list of paths                                                | appended                                                     |
| `env`                                                                   | attribute set                                                | merged by name; a variable set to different values conflicts |
| `preConfigure`, `postConfigure`, `preBuild`, `postBuild`, `postInstall` | lines                                                        | concatenated                                                 |
| `capLints`                                                              | `null` or `"allow"` … `"forbid"`                             | single value                                                 |
| `lints`                                                                 | `null`, `"cargo"` or a `[lints]` table                       | single value; two tables merge by tool and lint              |
| `src`                                                                   | `null` or a path                                             | single value                                                 |
| `workspaceMember`                                                       | `null`, `true` or a relative directory                       | single value                                                 |
| `overrideBuildRustCrateArgs`                                            | function or list of functions                                | all called, in layer order, last                             |
| `dropDependencies`                                                      | bool (only `crates.<key>`)                                   | single value                                                 |
| `skipNestedCrates`                                                      | `null` or bool (only `crates.<key>`)                         | single value; `null`: the option of the whole build          |
| `buildPlatform`                                                         | the build options above                                      | merged for crates built for the build platform               |
| `targetPlatform`                                                        | the build options above                                      | merged for all other crates                                  |
| `test.build`                                                            | the build options above                                      | merged in the test graph                                     |
| `test.run."*"`, `test.run.<kind>."*"`, `test.run.<kind>.<target>`       | run options                                                  | see below                                                    |
| `test.manifestDirInStore`                                               | bool, default `true`                                         | single value                                                 |
| `test.engine`                                                           | `"libtest"` (default) or `"nextest"`                         | single value                                                 |
| `test.nextest.package`                                                  | `null` or a package                                          | single value                                                 |
| `test.nextest.config`                                                   | path or attribute set                                        | sets merge, the more specific layer's lists are first        |
| `test.nextest.profile`                                                  | string, default `"default"`                                  | single value                                                 |
| `test.groups.<group>`                                                   | `filter`, `partitions`, `inputs`, `env`, `preRun`, `postRun` | by group and option, as in `test.run`                        |
| `checks.<name>.enable`                                                  | `null` or bool                                               | single value                                                 |
| `checks.clippy.args`                                                    | list of strings                                              | replaced by a definition, concatenated                       |
| `checks.clippy.tests`                                                   | bool                                                         | single value                                                 |
| `checks.docs.args`                                                      | list of strings                                              | replaced by a definition, concatenated                       |
| `doc.rustdocFlags`                                                      | list of strings                                              | appended                                                     |
| `doc.includeInDependents`                                               | bool, default `true`                                         | single value                                                 |
| `doc.features`                                                          | `"build"`, `"all"` or list of strings                        | single value; only for workspace members                     |
| `devInputs.enable`                                                      | bool, default `true`                                         | single value                                                 |
| `devInputs.inputs`                                                      | list of packages                                             | appended                                                     |
| `devInputs.env`                                                         | attribute set of values or `null`                            | merged by name; `null` leaves a variable out                 |

"Single value": different values in the layers that apply to a crate are a
conflict unless a priority decides, see [Merging](#merging). The options that
only `crates.<key>` has can't be set in `buildPlatform`, `targetPlatform` and
`test.build`, and neither can `doc`, see [API
documentation](/crate2nix/30_building/50_api_docs/#options). `test.build` has
no `devInputs`, either: it changes no build, only the [development
shell](/crate2nix/30_building/60_dev_shell/).

`lints`: `"cargo"` takes the `[lints]` of the crate's `Cargo.toml` (with
`lints.workspace = true` resolved from the workspace), which `crate2nix
generate` writes into `Cargo.nix` (and the JSON output) for local crates;
only its `rust` and `clippy` lints apply, as cargo passes only these to
`rustc`. A table has the structure of `[lints]`
(`{ rust.unsafe_code = "forbid"; clippy.all = { level = "warn"; priority = -1; }; }`);
tables of several layers merge by tool and lint. `buildRustCrate` turns
the lints into `rustc` flags, which needs a nixpkgs whose `buildRustCrate` knows
`lints`, or crate2nix's; with lints and `capLints = null`, it doesn't
cap them, so `deny` lints fail the build. `"0.16"` caps them at `"warn"`.

`test.manifestDirInStore`: whether the tests of a local crate are compiled
with `CARGO_MANIFEST_DIR` set to the crate's directory in its source in the
store, which still exists when they run (`env!("CARGO_MANIFEST_DIR")`), see
[Fixtures and `CARGO_MANIFEST_DIR`](/crate2nix/37_testing/20_tests/#fixtures-and-cargo_manifest_dir).
With `false`, it is the build directory, as in crate2nix 0.15. It changes only
the test build of the crate, and doesn't apply in JSON mode.

Run options: `enable` (`null` or bool), `engine` (`null`, `"libtest"` or
`"nextest"`; the most specific one wins, like `enable`, but for a target with
`harness = false` only that of the target itself counts), `inputs` (appended), `env` (merged by
name), `flags` (appended), `preRun`/`postRun` (concatenated), `runner` (one
value, only for a single target, see [A
runner](/crate2nix/37_testing/30_test_binaries/#a-runner-a-test-in-a-nixos-vm)). Across the
layers that apply to a crate, they merge like the settings. For a target,
`test.run."*"`, `test.run.<kind>."*"` and `test.run.<kind>.<target>` combine
from the general to the specific: the most specific `enable` that isn't `null`
and the most specific value of each variable of `env` win, lists and lines
come in that order. With no `enable`, a check runs all tests of its kinds
(`tests`: `lib`, `bins` and `integration`; `doctests`: `doc`); a check never
runs other kinds. `flags` go to the test executables, for `doc` as `rustdoc
--test-args`; `preRun` and `postRun` run around each test executable, in a
subshell with `env`, after the setup hooks of `inputs` in `preCheck`, which see
`env`, too (see [A test that needs a database](/crate2nix/37_testing/20_tests/#a-test-that-needs-a-database)).
A failing one stops the check, without its `postRun`. With cargo-nextest,
some of them work differently, see [How `test.run`
applies](/crate2nix/37_testing/35_nextest/#how-testrun-applies). The
targets are named as in `tests.json`, the library with `_` for `-`; `doc` has
one, the library. Priorities belong on single options (`test.run."*".flags =
lib.mkDefault [ … ]`): as for submodules in NixOS, a priority on a block
(`test.run = lib.mkDefault { … }`, or on a target) applies to the whole block,
which a definition with a higher priority replaces.

Top level:

| Option                                                                                                                                                                                                                                                                                                                           | Content                                                                                                          |
| :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :--------------------------------------------------------------------------------------------------------------- |
| `allCrates`                                                                                                                                                                                                                                                                                                                      | every crate in `Cargo.nix`                                                                                       |
| `localCrates`                                                                                                                                                                                                                                                                                                                    | workspace members and path dependencies                                                                          |
| `dependencyCrates`                                                                                                                                                                                                                                                                                                               | every crate that isn't local: registries and git                                                                 |
| `crates`                                                                                                                                                                                                                                                                                                                         | `crates.<name>` and `crates."<name>@<version>"`                                                                  |
| `warnings`                                                                                                                                                                                                                                                                                                                       | extra warnings, printed when the config is used                                                                  |
| `baseConfig`                                                                                                                                                                                                                                                                                                                     | pre-configured defaults, see [Base configs](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig) |
| `toolchain`                                                                                                                                                                                                                                                                                                                      | the Rust toolchain, see [Rust toolchain](/crate2nix/35_toolchains/10_choosing_a_toolchain/)                      |
| `rustProject.check`, `rustProject.sysrootSrc`                                                                                                                                                                                                                                                                                    | `rustProjectJson` for [rust-analyzer](/crate2nix/30_building/70_rust_analyzer/)                                  |
| `rootFeatures`, `featureUnification`, `resolverVersion`, `cargoProfile`, `testCargoProfile`, `cargoProfiles`, `applyCargoProfiles`, `cargoProfileDefaults`, `targetFeatures`, `extraTargetFlags`, `dotCargoConfig`, `localCratesSrc`, `localCratesFileset`, `skipNestedCrates`, `buildRustCrateForPkgs`, `defaultCrateOverrides` | see [Settings of the whole build](/crate2nix/30_building/20_crate2nix_config/#settings-of-the-whole-build)       |

For inspection, `Cargo.nix` (and JSON mode) also has
`crate2nixConfigCrates."<name>@<version>".<variant>`, the merged settings of
each crate (the variants are `normal`, `buildPlatform`, `tests` and
`buildPlatformTests`), and `crate2nixConfigLayers.<layer>` (e.g.
`crate2nixConfigLayers.crates."ring@0.17"`), each layer's settings as
written, before merging.

## Evaluation

* The modules are evaluated with `lib.evalModules` **once per `Cargo.nix`
  call** and package set: once for the target's `pkgs`, and once more for
  `pkgs.buildPackages` only when cross-compiling (the `pkgs` module
  argument differs). Never per crate.
* The layers (`allCrates`, `localCrates`, `dependencyCrates`, `crates.<key>`) are kept
  unmerged, as modules (`types.deferredModule`), with the priorities and
  files of their definitions. Each layer is evaluated once on its own,
  which also validates it.
* The generated per-crate data (dependencies, features, targets) stays out
  of the module system. crate2nix groups the `crates` keys by name once
  and, per crate and variant (normal, build platform, test graph, both),
  merges the definitions of the layers that apply with the module system's
  own `lib.modules.mergeDefinitions`, on first use. Crates without a
  `crates.<key>` of their own share the merged defaults of `allCrates` and
  `localCrates` or `dependencyCrates`, at most 8 merges; only crates with
  keys get merges of their own.
* Without a `crate2nixConfig` argument and without a `crate2nix-config.nix`,
  nothing is evaluated and every derivation stays as it is. (With
  `manifestsOnly`, `appliedCargoNix` and the `default.nix` of
  `generatedCargoNix` always pass a module, for `localCratesSrc`.)
* A config that sets nothing for a crate leaves that crate's derivation as
  it is: crate2nix only adds attributes that a layer sets.
* With modules, the settings of the whole build are read from the evaluated
  config (for the target's package set), before anything else: they decide
  the features and profiles that the graphs are built with. Without
  modules, the arguments and the defaults are used directly.

## Merging

For one crate, the settings of these layers are merged, if they apply to it:

1. `allCrates`
2. `localCrates` if the crate is local, `dependencyCrates` otherwise
3. `crates.<name>`
4. `crates."<name>@<partial version>"`, shorter versions first
   (`ring@0`, `ring@0.17`, `ring@0.17.8`)

plus, after each layer, its `buildPlatform` block for a crate built to run
during the build or its `targetPlatform` block for any other crate, and its
`test.build` block in the test graph. A crate gets one of the first two blocks,
so they never conflict with each other. `test.build` applies to a crate in both
roles; it has no `buildPlatform` or `targetPlatform` block of its own, so
settings only for the target's test builds aren't possible.

They merge like the definitions of a NixOS option, there is no implicit
"most specific wins":

* **Lists** (flags, inputs, patches) concatenate in the order above, so the
  flags of more specific layers come later and win where `rustc` lets the
  last flag win. `lib.mkBefore`/`lib.mkAfter` order the definitions within a
  layer.
* **Single values** (`capLints`, `src`, `workspaceMember`, a lint, a variable of `env`):
  equal values agree; different values are a **conflict** unless a priority
  decides. Make the general setting a default, or force the specific one:

  ```nix
  { lib, ... }:
  {
    allCrates.capLints = lib.mkDefault "allow";
    crates.my_macros.capLints = "warn"; # wins over the default
  }
  ```

  Without `lib.mkDefault`, evaluation stops with the module system's error,
  which names the crate (with e.g. `.buildPlatform` for that role) and where both
  values come from:

  ```text
  error: The option `crates."my_macros@0.1.0".capLints' has conflicting definition values:
  - In `/…/crate2nix-config.nix, via option allCrates': "allow"
  - In `/…/crate2nix-config.nix, via option crates.my_macros': "warn"
  Use `lib.mkForce value` or `lib.mkDefault value` to change the priority on any of these definitions.
  ```

* **Hooks** (`preBuild`, …) concatenate; `overrideBuildRustCrateArgs` functions
  concatenate and run after all other settings.
* **Base configs** define their settings with priority 1200, so any
  definition beats them; see [Base configs](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig).

crate2nix merges every combination up front (the shared defaults and each
crate with keys, in all four variants) when the config is first used, so
that conflicts show up before anything is built, also in a role that a
crate isn't built in.

`defaultCrateOverrides` (nixpkgs' crate overrides, or yours) apply after
them, inside `buildRustCrate`, as today. `buildInputs`,
`nativeBuildInputs`, `extraRustcOpts` and `extraRustcOptsForBuildRs` are
arguments of `buildRustCrate`, too: the config passes them as arguments,
which crate overrides don't change. So a crate override that sets one of
these lists, e.g. `buildInputs = [ openssl ];` in nixpkgs' override of
`openssl-sys`, keeps what the config adds, and the config's flags come
after those of the crate overrides. The other lists (`extraLinkFlags`,
`propagatedBuildInputs`, `patches`) and the hooks are attributes of the
crate: a crate override that sets one replaces what the config added, and
one that sets an attribute replaces a variable of `env` with the same
name; add to such crates in a crate override of your own.
`overrideBuildRustCrateArgs` functions don't see the four lists passed as
arguments. (With a `buildRustCrate` without `override`, they are
attributes, as the others.) A proc macro keeps `extraRustcOpts` as an attribute,
so that an `extraRustcOptsForProcMacro` of the crate still replaces it.

## Keys

Keys of `crates` follow cargo's package-id syntax, which crate2nix's
[profile overrides](/crate2nix/32_configuring/60_profiles/) use as well
(`package.<name>@<version>`, there only with the full version):

* `<name>`: every version of the package `<name>` (the name in `Cargo.toml`,
  with `-`).
* `<name>@<version>`: the versions that match a partial version, like
  `cargo pkgid ring@0.17`: every given part must be equal, a version
  without pre-release also matches pre-releases (`1.2.0` matches
  `1.2.0-alpha`), unlike with `cargo pkgid`.

Cargo's legacy `name:version` form is rejected with a hint to use `@`.

## Validation and warnings

Errors stop the evaluation. crate2nix reports all invalid keys and layer
settings at once; conflicts and errors of the module system come separately:

* **Names that aren't options** in a layer: crate2nix's own error (layers
  accept any name and crate2nix checks them), which names the layer and the
  files that define it, and suggests only options that exist; see the
  example below. Elsewhere (e.g. a typo at the top level), the module
  system's error.
* **Conflicting values** of a crate's settings, see [Merging](#merging).
* **Keys that name no crate**: checked against all crates in `Cargo.nix`,
  not only those in the evaluated graph, so a key for a crate of another
  member isn't an error; with suggestions:

  ```text
  error: crate2nix: invalid crate2nixConfig:
    * `crates."dep@9"`: no version of `dep` in Cargo.nix matches `9`, it has 1.2.3.
    * `crates."depp"`: there is no crate `depp` in Cargo.nix. Did you mean `dep`?
  ```

* **Settings that aren't options**, each with a hint:

  | Setting                                                                           | Instead                                                                  |
  | :-------------------------------------------------------------------------------- | :----------------------------------------------------------------------- |
  | `features`, `dependencies`, `buildDependencies`                                   | `rootFeatures`, `Cargo.toml`; `dropDependencies` for a workspace-hack    |
  | `crateName`, `version`, `edition`, `crateBin`, `procMacro`, `type`                | they come from `Cargo.toml`; `crates."<name>@<version>"` for one version |
  | `release`, `codegenUnits`, `-C opt-level`, `-C codegen-units` in `extraRustcOpts` | [cargo profiles](/crate2nix/32_configuring/60_profiles/)                 |
  | `buildTests`                                                                      | `testBuildOnly`, `runTests`, `checks.tests`; `test.build` for settings   |
  | `useClippy`                                                                       | `checks.clippy.enable`                                                   |

  All of them are reported together:

  ```text
  error: crate2nix: invalid crate2nixConfig:
    * `allCrates.buildPlatform.useClippy` (in `/…/crate2nix-config.nix`) is not an option:
      clippy isn't a setting of the build. It runs as a check of its own: set
      `checks.clippy.enable = true`, see …
    * `dependencyCrates.noSuchThing` (in `/…/crate2nix-config.nix`) is not an option.
    * `crates."my_macros".extraRustcOpt` (in `/…/crate2nix-config.nix`) is not an option.
      Did you mean `crates."my_macros".extraRustcOpts`?
    * `crates."my_macros".features` (in `/…/crate2nix-config.nix`) is not an option:
      crate2nix resolves the features of all crates before building them. Set the features of
      the workspace members with the `rootFeatures` option (or argument), and those of
      dependencies in Cargo.toml.
  ```

  (Wrapped here; each problem is one line.)

* **`checks` and `test.run` of crates that have neither**: only workspace
  members have checks and test runs. A key of `crates` that matches no member,
  but sets either, is an error:

  ```text
  error: crate2nix: invalid crate2nixConfig:
    * `crates."dep".checks.tests` (in `/…/crate2nix-config.nix`): only workspace members
      have checks and test runs, but the key matches only `dep@1.2.3`.
  ```

* **`test.run` settings for a target that a member doesn't have**, e.g.
  `crates.my_server.test.run.integration.apii`: an error when the tests run,
  before the first one. Which targets there are is only known after the test
  build, from its [`tests.json`](/crate2nix/37_testing/30_test_binaries/#the-test-targets-file-testsjson):

  ```text
  crate2nix: error: `crates."my_server".test.run.integration.apii` in crate2nixConfig:
  the test build of my_server has no such target. Its targets of this kind: api, fixture.
  ```

  The checks and `runTests` look for the targets of the kinds that they run;
  `runTests` with `targets` only checks those. If `Cargo.toml` has the target,
  but not this test build, e.g. a binary whose `required-features` aren't
  enabled, it is only a warning in the log.

* **Names in `env`** that are arguments of `buildRustCrate` (e.g. `src`) or
  attributes of the derivation (e.g. `name`), as they aren't environment
  variables.

* **Escape hatch**: `overrideBuildRustCrateArgs = attrs: { … }` changes any
  `buildRustCrate` argument, unchecked, as a crate override would. Its name
  says what it is.

**Warnings** point at settings that work but probably aren't meant:

* `-C target-cpu` or `-C target-feature` in `extraRustcOpts` that apply to
  crates built for the build platform, when cross-compiling.
  [`targetPlatform`](/crate2nix/32_configuring/40_build_platform_crates/#settings-for-the-crates-of-the-target)
  leaves these crates out.
* `checks` and `test.run` settings in the layers for several crates
  (`allCrates`, `localCrates`, `dependencyCrates`) that apply to no workspace
  member: all of those in `dependencyCrates` (unless a member comes from
  out-of-tree sources), and those for a test target that no member has:

  ```text
  evaluation warning: crate2nix: these settings of crate2nixConfig have no effect:
    * `dependencyCrates.checks.tests` (in `/…/crate2nix-config.nix`): only workspace
      members have checks and test runs, and none of them is in `dependencyCrates`.
    * `localCrates.test.run.integration.apii` (in `/…/crate2nix-config.nix`): neither Cargo.nix
      nor the sources have this test target for a workspace member in `localCrates`. Did you
      mean `api`?
  ```

  There is no warning for a target if a member's build may add tests to its
  source: if the member has a crate override, or settings for `src`, `workspaceMember`,
  `patches`, `preConfigure`, `postConfigure`, `preBuild` or
  `overrideBuildRustCrateArgs`, or if `localCratesSrc` returns a derivation.
  (crate2nix doesn't see crate overrides that `buildRustCrateForPkgs` sets
  itself.)

* `doc.features` in `dependencyCrates`, or in a `crates.<key>` that matches
  no workspace member: only members are documented with features of their
  own, see [API docs](/crate2nix/30_building/50_api_docs/#options).

Neither errors nor warnings: settings with `enable = false`, which ask for
nothing, and those that apply to some members only, e.g. a target in
`localCrates` that one member has.

## Evaluation cost

Without a config, nothing changes. A config costs a few hundredths of a second
per `Cargo.nix` call: evaluating the modules, checking them, and merging the
settings. That depends on the number of `crates` entries, not on the size of the
workspace. After that, applying the settings to a crate is a lookup.

For a generated workspace with 60 members (103 crates), a config with 42 crate
entries added 39% to the function calls for evaluating `allWorkspaceMembers` and
13% for evaluating the `build` of every member, including the evaluation of the
packages that it adds to `nativeBuildInputs`. With 20 entries that only set test
and check options, it was 18% and 5%.

## Not implemented yet

These parts of the design don't exist yet. Setting their options is an error.

* **Your own checks** (`checks.<name>.check`), see
  [Checks](/crate2nix/37_testing/10_checks/#not-implemented-yet).
* **Named variants** (`variants.<name>`) of the members with other features or
  another profile. Until then, use `build.override { features = …;
  cargoProfile = …; }`.

Checks, `runTests` and `test.run` in [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode) are missing, too.
