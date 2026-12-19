---
title: Development inputs
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Approved, not implemented yet. This page documents the API for
[#111](https://github.com/nix-community/crate2nix/issues/111). The open
questions of the first draft were decided in the review, see
[Decisions](#decisions); moving it to crate2nixConfig raised the [open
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
| `cargoNix.allWorkspaceMembers.devInputs`     | all workspace members and their dependencies |

It is a `pkgs.mkShell` derivation without any tools of its own, meant as an
input of your shell, where you add the tools you want. The inputs come from
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/), e.g. from
`crate2nix-config.nix` next to `Cargo.nix`, so the shell and the build can't
drift apart:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  baseConfig = "0.16";
  crates.my_server.buildInputs = [ pkgs.postgresql ];
}
```

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix { };
in
{
  devShells.default = pkgs.mkShell {
    inputsFrom = [ cargoNix.allWorkspaceMembers.devInputs ];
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
      crates.my_server.buildInputs = [ pkgs.postgresql ];
    };
  };
  devShells.default = pkgs.mkShell {
    inputsFrom = [ config.crate2nix.cargoNixResult.allWorkspaceMembers.devInputs ];
    packages = [ pkgs.rust-analyzer ];
  };
};
```

## What's in it

For every crate in the dependency graph of the selected members (including
build dependencies and, as tests are built in a dev shell, dev dependencies),
resolved with the settings of the whole build (`rootFeatures`,
`featureUnification`) and with the merged settings of the layers that apply to
the crate (`allCrates`, `localCrates` or `dependencyCrates`, `crates.<name>`):

* `buildInputs` and `nativeBuildInputs` of the layers, and those of the crate
  overrides (nixpkgs' ones and the
  [`defaultCrateOverrides`](/crate2nix/90_reference/30_options/#defaultcrateoverrides)
  option), e.g. `openssl`, `pkg-config`, `protobuf`,
* for the crates of the test graph, i.e. the selected members and their dev
  dependencies, also the settings of [`test.build`](/crate2nix/90_reference/30_options/#testbuild),
  as `cargo test` compiles them in the shell,
* the toolchain: that of the
  [`toolchain`](/crate2nix/35_toolchains/10_choosing_a_toolchain/) option, or
  else the one that `buildRustCrateForPkgs` uses (`rustc`, `cargo`), and the C
  compiler,
* the environment variables of the crate: the layers'
  [`env`](/crate2nix/90_reference/30_options/#env), and those that crate
  overrides set, taken the same way as `buildRustCrate` turns override
  attributes into the environment of the crate's build (`OPENSSL_NO_VENDOR`,
  `PROTOC`, `LIBCLANG_PATH`, ...),
* the inputs and variables of the [`devInputs` options](#options) below,
* no other tools: rust-analyzer, clippy, rustfmt and friends are up to you.

Settings that are build steps or flags for `rustc` aren't collected:
`patches`, `preConfigure`, `preBuild`, `postBuild`, `postInstall`,
`extraRustcOpts`, `extraLinkFlags`, `capLints`, `lints`, `src`, and the same
attributes of crate overrides. In the shell, cargo reads the profiles,
`.cargo/config.toml` and `[lints]` itself. `test.run` isn't collected either,
see [Open questions](#open-questions).

With [`featureUnification = "workspace"`](/crate2nix/32_configuring/20_feature_unification/)
(as in `baseConfig = "0.16"`), crates are collected with the unified features,
so the shell matches what `cargo build --workspace` needs.

## Options

Each layer has options for the shell only, which never change `build`:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  crates.my_server = {
    # The Nix build checks the queries against the data in `.sqlx/`.
    env.SQLX_OFFLINE = "true";
    # cargo in the shell checks them against a local database.
    devInputs.env.SQLX_OFFLINE = "false";
    devInputs.env.DATABASE_URL = "postgres://localhost/my_server";
    devInputs.inputs = [ pkgs.postgresql ];
  };
  # The bundled SQLite is compiled by cargo, so leave out the crate's
  # inputs and variables, e.g. LIBSQLITE3_SYS_USE_PKG_CONFIG.
  crates.libsqlite3-sys.devInputs.enable = false;
}
```

| Option             | Type             | Default | Meaning                                                                                       |
| :----------------- | :--------------- | :------ | :-------------------------------------------------------------------------------------------- |
| `devInputs.enable` | bool             | `true`  | whether the crate's inputs and environment variables are collected                            |
| `devInputs.inputs` | list of packages | `[ ]`   | more inputs of the shell for the crate; appended                                              |
| `devInputs.env`    | attribute set    | `{ }`   | environment variables of the shell for the crate; win over `env` and those of crate overrides |

All layers apply, `dependencyCrates` included: unlike checks, `devInputs` is
about the dependencies at least as much as about the workspace members.
Within a crate, the layers merge as usual: lists concatenate, and different
values of a variable in `devInputs.env` are a conflict unless a priority
(`lib.mkDefault`, `lib.mkForce`) decides, see
[Merging](/crate2nix/90_reference/40_crate2nix_config_semantics/#merging).
`devInputs.inputs` and `devInputs.env` only count if `devInputs.enable` is
`true`. Unlike `test.build`, they have no other settings of a layer: there is
nothing to compile.

A setting of the whole build, like `rootFeatures`, decides for all crates:

| Option        | Type          | Default | Meaning                                                                  |
| :------------ | :------------ | :------ | :----------------------------------------------------------------------- |
| `devShellEnv` | attribute set | `{ }`   | environment variables of every `devInputs`; win over those of all crates |

```nix
# crate2nix-config.nix
{ pkgs, lib, ... }:
{
  # Two crates disagree, see "Semantics".
  devShellEnv.OPENSSL_DIR = "${lib.getDev pkgs.openssl}";
}
```

It applies to every `devInputs` attribute of the `Cargo.nix`. For variables
and packages of a single shell, use your own `mkShell`, as above.

No base config sets any of these options: `devInputs` is an attribute that is
only evaluated if you use it.

## Semantics

* If two crates set the same environment variable to different values,
  evaluating `devInputs` fails with an error naming both crates and the layers
  or crate overrides that set them. To resolve it, set the variable in
  `devShellEnv`, or set it to the other crate's value with
  `crates.<name>.devInputs.env.<VAR>`. Setting it in your own `mkShell`
  isn't enough, since the error comes from `devInputs` itself.
* Inputs are deduplicated. Their order follows the dependency order of the
  crates.
* Keys of `crates` that name no crate of the `Cargo.nix` are an error, as for
  every option, see [Validation and
  warnings](/crate2nix/90_reference/40_crate2nix_config_semantics/#validation-and-warnings).
  A crate that is in the `Cargo.nix` but not in the selected graph is fine.
* Cross-compilation: the modules are evaluated with the package set of each
  platform, as for the build. `nativeBuildInputs` are for the build platform
  and `buildInputs` for the host platform, and the settings of
  [`buildPlatform`](/crate2nix/90_reference/30_options/#buildplatform) apply to
  the crates of the build platform, so
  `pkgsCross.<target>.callPackage ./Cargo.nix { }` gives inputs for cross
  development (with cargo, you still need `--target`).
* Evaluating `devInputs` evaluates the settings and the crate overrides of all
  crates in the graph, but builds nothing except the inputs themselves.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) provides the same attributes and options.
  `test.build` applies only to the tested workspace members there, as for the
  test builds.

## Decisions

* `devInputs` instead of `devShell`, since it contains no tools: they are left
  to the user.
* It is an attribute of `rootCrate`, `workspaceMembers.<name>` and
  `allWorkspaceMembers`, so the selection of crates is clear from the context.
* The inputs and environment variables come from the same `crate2nixConfig`
  settings as the build, and from crate overrides, which still work.
* Conflicting environment variables fail the evaluation, unless
  `devShellEnv` decides.

## Open questions

* The earlier draft of this proposal collected the inputs only from crate
  overrides passed as `defaultCrateOverrides` to `Cargo.nix`, and resolved
  conflicts in the user's `mkShell`. With crate2nixConfig, the settings live in
  one place that every import of the `Cargo.nix` shares, layers select the
  crates (`devInputs.enable`), and a conflict has a place to be resolved
  before the evaluation fails.
* Should the shell also get `test.run."*".inputs` and `env` of the members,
  for `cargo test`? Their setup hooks, e.g. `postgresqlTestHook`, run in the
  `checkPhase` of a check, not when entering a shell, and the variables may
  differ per test target, so this proposal leaves them out.
* Should the [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts)
  get `crate2nix.devShell.enable`, which sets `devShells.default` to a
  `mkShell` with `allWorkspaceMembers.devInputs` and the packages of a
  `crate2nix.devShell.packages` option?
