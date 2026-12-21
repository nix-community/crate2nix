---
title: Development inputs
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet. This page documents the API for
[#111](https://github.com/nix-community/crate2nix/issues/111). The first draft
was approved, and its open questions were decided in the review, see
[Decisions](#decisions). This version configures it in crate2nixConfig instead
of with crate overrides passed to `Cargo.nix`, see [Changes since the
review](#changes-since-the-review); it is under review, with the [open
questions](#open-questions) at the end.
:::

Crates with native dependencies need the same libraries and tools in your
development shell (for `cargo build`, rust-analyzer, ...) as in the Nix build.
Usually you list them twice: in
[`crate2nixConfig`](/crate2nix/32_configuring/30_native_dependencies/) for
crate2nix and in `mkShell` for cargo. `devInputs` collects them from the crate
graph instead, with the settings that the crates are built with.

`devInputs` is an attribute next to `build` and
[`testBuildOnly`](/crate2nix/37_testing/30_test_binaries/), so which crates it
covers is clear from where you take it:

| Attribute                                    | Collects the inputs of                       |
| :------------------------------------------- | :------------------------------------------- |
| `cargoNix.rootCrate.devInputs`               | the root crate and its dependencies          |
| `cargoNix.workspaceMembers.<name>.devInputs` | one member and its dependencies              |
| `cargoNix.allWorkspaceMembersDevInputs`      | all workspace members and their dependencies |

It is a `pkgs.mkShell` derivation without any tools of its own, meant as an
input of your shell, where you add the tools you want. The inputs come from
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/), e.g. from
`crate2nix-config.nix` next to `Cargo.nix`, so the shell and the build use the
same settings:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  baseConfig = "0.16";
  crates.openssl-sys = {
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.openssl ];
  };
}
```

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix { };
in
{
  devShells.default = pkgs.mkShell {
    inputsFrom = [ cargoNix.allWorkspaceMembersDevInputs ];
    packages = [ pkgs.rust-analyzer pkgs.cargo-watch ];
  };
}
```

With the [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts),
take it from `cargoNixResult`, which is called with `crate2nix.config`:

```nix
perSystem = { config, pkgs, ... }: {
  crate2nix = {
    cargoNix = ./Cargo.nix;
    config = { pkgs, ... }: {
      crates.openssl-sys.buildInputs = [ pkgs.openssl ];
    };
  };
  devShells.default = pkgs.mkShell {
    inputsFrom = [ config.crate2nix.cargoNixResult.allWorkspaceMembersDevInputs ];
    packages = [ pkgs.rust-analyzer ];
  };
};
```

## What's in it

For every crate in the dependency graph of the selected members (including
build dependencies and, as tests are built in a dev shell, dev dependencies),
resolved with the settings of the whole build (`rootFeatures`,
`featureUnification`), with the settings of the layers that apply to the crate,
merged as for its build (see
[Merging](/crate2nix/90_reference/40_crate2nix_config_semantics/#merging)), and
with its crate overrides:

* `buildInputs`, `nativeBuildInputs` and `propagatedBuildInputs` of the layers
  and of the crate overrides, e.g. `openssl`, `pkg-config`, `protobuf`. The
  crate overrides are those of the
  [`defaultCrateOverrides`](/crate2nix/90_reference/30_options/#defaultcrateoverrides)
  option (by default nixpkgs' ones) and the results of
  [`overrideBuildRustCrateArgs`](/crate2nix/90_reference/30_options/#overridebuildrustcrateargs).
* For the crates of the test graph, which `cargo test` compiles in the shell,
  the settings of the test build: those of
  [`test.build`](/crate2nix/90_reference/30_options/#testbuild) count, too. In
  `Cargo.nix`, that is the members' whole graph for their tests, as for
  `testBuildOnly`. Where the test build of a crate and its normal build
  differ, e.g. in a variable, the test build wins.
* The toolchain: that of the
  [`toolchain`](/crate2nix/35_toolchains/10_choosing_a_toolchain/) option, or
  else the one that `buildRustCrateForPkgs` uses (`rustc`, `cargo`), and the C
  compiler.
* The environment variables of the crate:
  * the layers' [`env`](/crate2nix/90_reference/30_options/#env),
  * the `env.*` attributes of its crate overrides,
  * the other attributes that its crate overrides add or change, as
    `buildRustCrate` passes them on to the derivation (e.g.
    `LIBSQLITE3_SYS_USE_PKG_CONFIG`, `LIBCLANG_PATH`), except the arguments
    of `buildRustCrate` (`src`, `extraRustcOpts`, …), its hooks, and the
    attributes that `mkDerivation` treats specially (`name`, `patches`,
    `passthru`, `meta`, …). Attributes of the crate in `Cargo.nix`
    (`sha256`, `edition`, …) are never variables.

  Values become strings as in `mkDerivation`: `true` is `"1"`, `false` is
  `""`, a package its output path. As in the build, a crate override replaces
  a variable of the layers' `env`.
* The inputs and variables of the [`devInputs` options](#options) below.
* No other tools: rust-analyzer, cargo-watch and friends are up to you. A
  `toolchain` from rust-overlay or fenix often contains clippy and rustfmt,
  which the shell then has, too.

Settings that are build steps or flags for `rustc` aren't collected, from the
layers or from crate overrides: `patches`, `preConfigure`, `postConfigure`,
`preBuild`, `postBuild`, `postInstall` (and `prePatch`, `postPatch`,
`preInstall` of crate overrides), `extraRustcOpts`, `extraRustcOptsForBuildRs`,
`extraLinkFlags`, `capLints`, `lints`, `src`, `dropDependencies`,
`skipNestedCrates`. Neither are the settings of the whole build that become
`rustc` flags, `targetFeatures` and `extraTargetFlags`: cargo needs them in
`RUSTFLAGS` or `.cargo/config.toml`. In the shell, cargo reads the profiles,
`.cargo/config.toml` and `[lints]` itself. `test.run` isn't collected either,
see [Open questions](#open-questions).

With [`featureUnification = "workspace"`](/crate2nix/32_configuring/20_feature_unification/)
(as in `baseConfig = "0.16"`), crates are collected with the unified features,
so the shell matches what `cargo build --workspace` needs.

Overrides that are built into a custom `buildRustCrateForPkgs`
(`pkgs.buildRustCrate.override { defaultCrateOverrides = …; }`) are invisible
to `devInputs`, as crate2nix can't call them: use the `defaultCrateOverrides`
option or the settings of a layer instead.

## Options

Each layer has settings for the shell only, which never change `build`, in a
block `devInputs`:

```nix
# crate2nix-config.nix
{ pkgs, lib, ... }:
{
  # A lean shell: only the inputs of the local crates and of openssl-sys.
  dependencyCrates.devInputs.enable = lib.mkDefault false;
  crates.openssl-sys.devInputs.enable = true;

  crates.my_server = {
    # The Nix build checks the queries against the data in `.sqlx/`.
    env.SQLX_OFFLINE = "true";
    # cargo in the shell checks them against a local database.
    devInputs.env.SQLX_OFFLINE = null;
    devInputs.env.DATABASE_URL = "postgres://localhost/my_server";
    devInputs.inputs = [ pkgs.postgresql ];
  };
}
```

| Option             | Type                    | Default | Meaning                                                                                                 |
| :----------------- | :---------------------- | :------ | :------------------------------------------------------------------------------------------------------ |
| `devInputs.enable` | bool                    | `true`  | whether the crate's inputs and environment variables are collected                                      |
| `devInputs.inputs` | list of packages        | `[ ]`   | more inputs of the shell for the crate; appended                                                        |
| `devInputs.env`    | attribute set of values | `{ }`   | variables of the shell for the crate; win over its `env` and its crate overrides; `null` leaves one out |

* **Scope**: all layers apply, `dependencyCrates` included: unlike checks,
  `devInputs` is about the dependencies at least as much as about the workspace
  members. The block is a setting of the layers `allCrates`, `localCrates`,
  `dependencyCrates` and `crates.<key>`, and of their `buildPlatform` and
  `targetPlatform`, but not of `test.build`. It has only these three options,
  none of the other settings of a layer.
* **Merging**, as for every setting of a layer: `inputs` concatenate, and
  different values of `enable` or of a variable in `env` are a conflict unless
  a priority (`lib.mkDefault`, `lib.mkForce`) decides, as with
  `dependencyCrates` and `crates.openssl-sys` above.
* `devInputs.env` takes the same values as `env` (strings, paths, packages,
  integers, booleans), and `null`. It wins over the variables of the same
  crate, not over those of other crates. `allCrates.devInputs.env.<VAR>` sets
  the variable for every crate, so it decides between crates, too.
* `devInputs.inputs` and `devInputs.env` only count if `devInputs.enable` is
  `true`.
* No base config sets these options; they change no derivation except
  `devInputs`.

## Semantics

* If two crates set the same environment variable to different values,
  evaluating `devInputs` fails with an error naming both crates and the layers
  or crate overrides that set them. To resolve it, decide for all crates with
  `allCrates.devInputs.env.<VAR>`, or for one with
  `crates.<name>.devInputs.env.<VAR>` (the other crate's value, or `null`).
  Setting it in your own `mkShell` isn't enough, since the error comes from
  `devInputs` itself.
* Inputs are deduplicated. Their order follows the dependency order of the
  crates.
* Keys of `crates` that name no crate of the `Cargo.nix` are an error, as for
  every option, see [Validation and
  warnings](/crate2nix/90_reference/40_crate2nix_config_semantics/#validation-and-warnings).
  A crate that is in the `Cargo.nix` but not in the selected graph is fine.
* Evaluating `devInputs` evaluates the settings and the crate overrides of all
  crates in the graph, but builds nothing except the inputs themselves.
* Cross-compilation: the modules are evaluated with the package set of each
  platform, as for the build, and the settings of
  [`buildPlatform`](/crate2nix/90_reference/30_options/#buildplatform) and
  [`targetPlatform`](/crate2nix/90_reference/30_options/#targetplatform) apply
  to the crates of each platform. The inputs land where `mkShell` expects them:
  `nativeBuildInputs` of all crates and `buildInputs` of the crates of the
  build platform (build scripts and their dependencies, proc-macros) in
  `nativeBuildInputs` and `depsBuildBuild`, `buildInputs` of the target's
  crates in `buildInputs`. A crate built for both platforms often sets a
  variable to a different value for each, e.g. a path to a library: that is a
  conflict as above, which cargo itself would solve with target-prefixed
  variables. `pkgsCross.<target>.callPackage ./Cargo.nix { }` thus gives the
  inputs for cross development, but not a complete setup for cargo: you still
  need `--target`, a toolchain with the target's standard library, and
  `CARGO_TARGET_<TRIPLE>_LINKER`, which `buildRustCrate` doesn't need.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) provides the same attributes and options.
  `test.build` applies only to the tested workspace members there, as for the
  test builds.

## Decisions

Decided in the review of the first draft:

* `devInputs` instead of `devShell`, since it contains no tools: they are left
  to the user.
* It is an attribute of `rootCrate` and `workspaceMembers.<name>`, and there is
  one for all workspace members, so the selection of crates is clear from the
  context.
* Environment variables are taken the way crate overrides set them.
* Conflicting environment variables fail the evaluation.

## Changes since the review

* The first draft collected the inputs only from crate overrides, passed as
  `defaultCrateOverrides` to `Cargo.nix`, and left conflicts to the user's
  `mkShell`, which couldn't resolve them, since evaluating `devInputs` fails
  first. With crate2nixConfig, the settings live in one place that every
  import of the `Cargo.nix` shares, the layers' settings and the crate
  overrides both count, layers select the crates (`devInputs.enable`), and
  `devInputs.env` resolves a conflict where it occurs. Conflicts still fail
  the evaluation.
* `allWorkspaceMembers.devInputs` is now `allWorkspaceMembersDevInputs`, like
  `allWorkspaceMembersChecks` and `allWorkspaceMembersTestBuildOnly`:
  `allWorkspaceMembers` is the build derivation of all members.

## Open questions

* Is `allCrates.devInputs.env` enough to resolve conflicts between crates, or
  is a setting of the whole build (e.g. `devInputsEnv`) clearer, which no
  `devInputs.enable` and no crate's own `devInputs.env` affects?
* Should the shell also get `test.run."*".inputs` and `env` of the members,
  for `cargo test`? Their setup hooks, e.g. `postgresqlTestHook`, run in the
  `checkPhase` of a check, not when entering a shell, and the variables may
  differ per test target, so this proposal leaves them out.
* Should `devInputs` set `CARGO_TARGET_<TRIPLE>_LINKER` and `CC_<target>` when
  cross-compiling?
* Should the [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts)
  get `crate2nix.devShell.enable`, which sets `devShells.default` to a
  `mkShell` with `allWorkspaceMembersDevInputs` and the packages of a
  `crate2nix.devShell.packages` option?
