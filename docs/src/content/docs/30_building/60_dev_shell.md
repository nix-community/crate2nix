---
title: Development shell
---

Crates with native dependencies need the same libraries, tools and environment
variables in your development shell (for `cargo build`, rust-analyzer, ...) as in the
Nix build. `devInputs` collects them from the crates, so that you configure them once,
for example in `crate2nix-config.nix` next to `Cargo.nix`:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  baseConfig = "0.16";
  crates.my_server = {
    nativeBuildInputs = [ pkgs.protobuf ];
    env.APP_NAME = "my server";
  };
}
```

Use `devInputs` in the `inputsFrom` of your shell, and add the tools that you want:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix { };
in
{
  devShells.default = pkgs.mkShell {
    inputsFrom = [ cargoNix.allWorkspaceMembersDevInputs ];
    packages = [ pkgs.rust-analyzer ];
  };
}
```

`nix develop` now has `rustc` and `cargo`, `protoc`, `APP_NAME`, and everything that the
dependencies need, e.g. `pkg-config` and OpenSSL for `openssl-sys`.

With the [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts), take
it from `cargoNixResult`:

```nix
perSystem = { config, pkgs, ... }: {
  crate2nix.cargoNix = ./Cargo.nix;
  devShells.default = pkgs.mkShell {
    inputsFrom = [ config.crate2nix.cargoNixResult.allWorkspaceMembersDevInputs ];
    packages = [ pkgs.rust-analyzer ];
  };
};
```

If rust-analyzer should also use the build script results and proc-macros of the Nix
build, see [rust-analyzer](/crate2nix/30_building/70_rust_analyzer/).

## With devshell

If your flake defines its shells with [devshell](https://numtide.github.io/devshell/) and its
[flake-parts module](https://flake.parts/options/devshell.html), let crate2nix's
[flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts) add the
`allWorkspaceMembersDevInputs` to them. `addToDevshells` lists the shells by name:

```nix
imports = [
  inputs.devshell.flakeModule
  inputs.crate2nix.flakeModules.default
];
perSystem = { pkgs, ... }: {
  crate2nix.cargoNix = ./Cargo.nix;
  crate2nix.addToDevshells = [ "default" ];
  # Your own settings of the shell, merged with those of crate2nix.
  devshells.default.packages = [ pkgs.rust-analyzer ];
};
```

devshell doesn't run the setup hooks of packages, which tell e.g. pkg-config and the C
compiler where the libraries are. So `devshell.packagesFrom` with `devInputs` isn't
enough. crate2nix runs the hooks in a small build, and the shell loads the environment
variables that they set.

* **Your settings win.** If a program is both in your `packages` and in the inputs of the
  crates, the shell has yours. A variable in the `env` of the shell wins over that of the
  crates, also with `unset = true`. Search paths and compiler flags, such as
  `PKG_CONFIG_PATH`, are joined, with yours first. Values from outside of the shell
  come after those of the crates, or after yours if the shell sets the variable.
* **Startup steps** of the shell that use or set the crates' variables must run after
  crate2nix's: `devshell.startup.<name>.deps = [ "crate2nix" ]`. This includes
  `bash.extra`: set variables in `env` instead. An `env` entry with `eval` can't use the
  crates' variables, as they are set later.
* **Only programs and variables** are added. Shell functions of setup hooks, and values
  that refer to the directory of a build, are not.
* **Tools that every Nix build has**, such as `make` and `patch`, are not added, unlike
  with `mkShell`. Add them to `packages` if a build script needs them.
* **Check the names**: devshell creates a new shell for a name that you don't define.

## Which crates

| Attribute                                    | Collects from                                                              |
| :------------------------------------------- | :------------------------------------------------------------------------- |
| `cargoNix.allWorkspaceMembersDevInputs`      | all workspace members and their dependencies                               |
| `cargoNix.workspaceMembers.<name>.devInputs` | one member and its dependencies                                            |
| `cargoNix.rootCrate.devInputs`               | the root crate and its dependencies, if the `Cargo.nix` has a `rootCrate`  |

Dependencies include build dependencies and, for the tests, the dev-dependencies of the
members. For several members, use `allWorkspaceMembersDevInputs`: with several `devInputs`
in one `inputsFrom`, the first value of a variable wins, without an error for conflicts.

## What it contains

* The **toolchain** that builds the crates: `rustc`, `cargo` and the C compiler, or
  your [`toolchain`](/crate2nix/35_toolchains/10_choosing_a_toolchain/). There are no
  other tools, such as rust-analyzer.
* The **inputs** of the crates: `buildInputs`, `nativeBuildInputs` and
  `propagatedBuildInputs`.
* The **environment variables** of the crates: `env`, and the variables that crate
  overrides set.

They come from [`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/) and from
the [crate overrides](/crate2nix/32_configuring/30_native_dependencies/), including
nixpkgs' overrides for popular crates. The settings are those of the test builds, so
[`test.build`](/crate2nix/90_reference/30_options/#testbuild) counts, too.

Not included are:

* Build steps, patches, and flags for `rustc`. cargo reads its profiles, `[lints]` and
  `.cargo/config.toml` itself. If you set `targetFeatures` or `extraRustcOpts`, set
  `RUSTFLAGS` or `.cargo/config.toml` for cargo.
* [What tests need only to run](#what-tests-need-to-run) (`test.run`), and the settings
  of `example.build` and `bench.build`.
* `propagatedNativeBuildInputs` and `depsBuildBuild` of a crate override.
* Crate overrides inside of a custom `buildRustCrateForPkgs`, which crate2nix can't see.
  Use the
  [`defaultCrateOverrides`](/crate2nix/90_reference/30_options/#defaultcrateoverrides)
  option for them.

## Settings for the shell only

`devInputs` in a layer changes only the shell, never a build:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  crates.my_server = {
    # The Nix build checks the queries against the data in `.sqlx/`.
    env.SQLX_OFFLINE = "true";
    # In the shell, cargo checks them against a local database.
    devInputs.env.SQLX_OFFLINE = null;
    devInputs.env.DATABASE_URL = "postgres://localhost/my_server";
    devInputs.inputs = [ pkgs.postgresql ];
  };
}
```

* `devInputs.inputs` adds packages.
* `devInputs.env` sets variables. They win over the crate's own ones, and `null` removes
  one.
* `devInputs.enable = false` leaves out all that a crate needs.

For a small shell, leave out the dependencies except for some:

```nix
# crate2nix-config.nix
{ lib, ... }:
{
  dependencyCrates.devInputs.enable = lib.mkDefault false;
  crates.openssl-sys.devInputs.enable = true;
}
```

The [option reference](/crate2nix/90_reference/30_options/#devinputsenable) has the
details.

## What tests need to run

`devInputs` has what the tests are compiled with, but not the `inputs` and `env` of
[`test.run`](/crate2nix/37_testing/10_checks/), which only the Nix checks use. So
`cargo test` in the shell can fail where the check passes. Setup hooks such as
`postgresqlTestHook` start their service in the check, not when you enter a shell, and
variables for the build sandbox often don't fit your machine.

Add what the tests need in the shell yourself, either with `devInputs`:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  crates.my_server = {
    # For the Nix check.
    test.run."*".inputs = [
      pkgs.postgresql
      pkgs.postgresqlTestHook
    ];
    # For `cargo test` in the shell, with a database that you start.
    devInputs.inputs = [ pkgs.postgresql ];
    devInputs.env.DATABASE_URL = "postgres://localhost/my_server";
  };
}
```

or in the `packages` and variables of your own `mkShell`.

## Environment variables

A variable that you set in your own `mkShell` wins over the one from the crates.

A shell has one value for each variable. If two crates need different values, evaluating
`devInputs` fails, naming the crates and where they get the values:

```text
error: crate2nix: the crates of `all-workspace-members-dev-inputs` set environment variables to different values:
  * APP_NAME:
      "my server" for `my_server@0.1.0`, set by `crates."my_server".env.APP_NAME` (in `/src/crate2nix-config.nix`)
      "my tool" for `my_tool@0.1.0`, set by `crates."my_tool".env.APP_NAME` (in `/src/crate2nix-config.nix`)
```

Choose the value for all crates with `allCrates.devInputs.env.APP_NAME = "my server";`, or
leave out one crate's value with `crates.my_tool.devInputs.env.APP_NAME = null;`. Setting
the variable in your `mkShell` isn't enough, since `devInputs` fails before.

:::note
`nix-shell` without `--pure` keeps the variables of the shell that you start it from. If one
has the name of a crate's variable, it wins, too. `nix develop` isn't affected.
:::

## Cross-compilation

`pkgsCross.<target>.callPackage ./Cargo.nix { }` has the `devInputs` for cross-compiling:
build scripts, proc-macros and their dependencies get inputs for the build platform, the
other crates those for the target. cargo needs more than that, which `devInputs` doesn't
set: `--target`, a toolchain with the target's standard library, and
`CARGO_TARGET_<TRIPLE>_LINKER`.

Two more things are missing in a `mkShell` with `inputsFrom`:

* **The C compiler for build scripts and proc-macros**, without which they don't link. Add
  it to your shell: `depsBuildBuild = [ pkgs.buildPackages.stdenv.cc ];`, with the `pkgs`
  for cross-compiling.
* **Native libraries of build dependencies**: the shell has them, but pkg-config doesn't
  find them.
