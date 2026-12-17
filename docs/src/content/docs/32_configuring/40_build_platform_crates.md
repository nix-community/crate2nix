---
title: Build-platform and target crates
description: Settings only for the crates that run during the build (build scripts, proc-macros), or only for the crates of the target.
---

Every crate is compiled in one of two roles: build scripts, proc-macros and
their dependencies **run during the build**, on the build platform; all other
crates are **crates of the target**. Each layer of
[crate2nixConfig](/crate2nix/30_building/20_crate2nix_config/) can give the
crates of each role settings of their own.

## Settings for the crates that run during the build

Build scripts, proc-macros and their dependencies run on the build platform
while the other crates are compiled. `buildPlatform` gives them settings of
their own:

```nix
{
  # No debug info for the crates that run during the build, here a
  # proc-macro, also in a debug build of the workspace.
  crates.serde_derive.buildPlatform.extraRustcOpts = [ "-C" "debuginfo=0" ];

  # CPU-specific flags for your own crates (also for your proc-macros;
  # `targetPlatform` below leaves those out).
  localCrates.extraRustcOpts = [ "-C" "target-cpu=x86-64-v3" ];
}
```

`buildPlatform` applies after the settings for both roles. A crate that is
both a normal and a build dependency (e.g. `serde` used by a build script
and by the crate) is compiled twice when `buildPlatform` settings apply to
it; see [the caveat below](#crates-in-both-roles).

For optimization levels, use cargo's `build-override` in
[profiles](/crate2nix/32_configuring/60_profiles/) instead: `opt-level` in
`extraRustcOpts` is [rejected](/crate2nix/90_reference/40_crate2nix_config_semantics/#validation-and-warnings).

## Settings for the crates of the target

`targetPlatform` is the counterpart of `buildPlatform`: its settings apply to
all crates except those that run during the build. Every crate is compiled for
exactly one of the two roles at a time, also when you don't cross-compile.
A proc-macro never counts as a crate of the target, also not [as a workspace
member](#proc-macro-workspace-members) that you build directly.

Use it for flags or a toolchain that build scripts and proc-macros can't be
compiled with. For example, [Kani](https://github.com/model-checking/kani) and
[Miri](https://github.com/rust-lang/miri) compile the crates of the target with
a `rustc` driver of their own, while proc-macros and build scripts must stay
ordinary libraries and programs that run during the build:

```nix
# `kaniRustc`: a package with Kani's compiler driver as `bin/rustc`, based on
# the same version of rustc that builds the other crates.
{
  allCrates.targetPlatform = {
    extraRustcOpts = [ "--cfg=kani" ];
    overrideBuildRustCrateArgs = _: { rust = kaniRustc; };
  };
}
```

Proc-macros, build dependencies and everything they depend on keep the plain
`rustc`, without the flag, and their derivations stay the same.

The [Kani sample project](https://github.com/nix-community/crate2nix/tree/master/sample_projects/kani_target_platform)
contains a complete configuration with a pinned upstream Kani release and its
matching nightly Rust compiler. It verifies a crate2nix-built library with
Kani's standalone driver, including a dependency compiled for both roles.
Run it on x86_64 Linux from a crate2nix checkout:

```sh
nix-build --extra-experimental-features flakes sample_projects/kani_target_platform
```

`targetPlatform` works in every layer, e.g. for CPU-specific flags that reach
neither your proc-macros nor the dependencies of your build scripts:

```nix
{
  localCrates.targetPlatform.extraRustcOpts = [ "-C" "target-cpu=x86-64-v3" ];
}
```

What to know:

* **Both compilers must be the same version of `rustc`.** The compiler of the
  target crates loads the proc-macros and links build scripts with the build
  dependencies, which the plain `rustc` compiled. With another version, it fails
  with error E0514 ("compiled by an incompatible version of rustc"). Build all
  crates with the toolchain that the driver is based on (`buildRustCrateForPkgs`)
  and set only the driver in `targetPlatform`.
* **Build scripts belong to their crate.** The `build.rs` of a target crate is
  compiled in the derivation of that crate. `targetPlatform.extraRustcOpts`
  doesn't reach it (`extraRustcOptsForBuildRs` does), but a `rust` set with
  `overrideBuildRustCrateArgs` compiles it, too. So `kaniRustc` must also be
  able to compile an ordinary program that runs during the build.
* **Checks and test builds use these settings, too.** For Kani or Miri, import
  `Cargo.nix` a second time with this config, so that the normal builds and
  checks stay as they are. The `clippy` check compiles the member itself with
  `clippy-driver`, which must match the version of `rustc` as well.
* **Crates in both roles** are compiled twice, as with `buildPlatform`, which
  needs crate2nix's `buildRustCrate`; see [the caveat
  below](#crates-in-both-roles).

<!-- markdownlint-disable MD033 -->
<details>
<summary>Why the names <code>buildPlatform</code> and <code>targetPlatform</code>?</summary>

The two roles have different names in other tools:

|                 | Runs during the build | What you build             |
| :-------------- | :-------------------- | :------------------------- |
| crate2nixConfig | `buildPlatform`       | `targetPlatform`           |
| cargo           | host                  | target                     |
| nixpkgs         | `buildPlatform`       | `hostPlatform`             |
| Bazel, Buck2    | execution platform    | target platform            |

`buildPlatform` is nixpkgs' term. Cargo's "host" for the same role would be
misleading in Nix code, where the host is the platform that the result runs on.

`targetPlatform` agrees with cargo (`cargo build --target`), Bazel and Buck2.
The drawback: in nixpkgs, `targetPlatform` is the platform that a *compiler*
generates code for, which has no meaning for an ordinary crate.

nixpkgs' `hostPlatform` would be misleading, too: cargo calls the build machine
the host, so cargo users would read it as the opposite role.

Both names stand for a role rather than a machine: without cross-compiling, the
platforms are the same, but each crate still gets only the settings of its role.

</details>
<!-- markdownlint-enable MD033 -->

## Proc-macro workspace members

A proc-macro always runs during the build, so a crate with a proc-macro library
always has the `buildPlatform` role, with everything it depends on. That also
applies if you build it directly: in `workspaceMembers.<macro>.build`,
`rootCrate.build`, `allWorkspaceMembers`, the test builds and the checks. Cargo
also builds a proc-macro library for the host, even with
`cargo build -p <macro> --target …`.

* The direct build is the same derivation that the crates which use the macro
  get, if the macro and its dependencies have the same features.
* When cross-compiling, proc-macro members are built for the build platform, and
  their tests run there. The `pkgs` of their `test.run.inputs` is the build
  platform's, too.
* With `featureUnification = "workspace"` and resolver "2" or "3", the features
  of the direct build (`rootFeatures`, by default the macro's default features)
  also count where other members use the macro, as with cargo.
* In its test build, the dev-dependencies have the `buildPlatform` role as well.
  If the roles differ, they are compiled once more for these tests. With
  `featureUnification = "workspace"`, the features that they enable also count for
  the build platform's crates in the test builds of other members, as with cargo.

Some differences to cargo remain, the first two because crate2nix builds a whole
package in one derivation, with one set of dependencies:

* **Integration tests**: cargo compiles the unit tests and documentation tests of
  a proc-macro for the host, but the files in `tests/` for the target. Here, all of
  them have the `buildPlatform` role, so `targetPlatform` can't set options for
  them. Settings in `test.build` apply in both roles.
* **Binaries** in the same package as a proc-macro: cargo builds them for the
  target. Here, they have the `buildPlatform` role, too. When cross-compiling,
  crate2nix warns that they are built for the build platform; move them to a
  package of their own.
* **Profiles**: cargo leaves out the profile's `build-override` section for a
  proc-macro that is built directly, but not for its dependencies. crate2nix
  applies it to both, so that the macro isn't compiled twice.
* **Resolver "1"** when cross-compiling: dependencies that a macro only has on the
  build platform (`[target.'cfg(…)'.dependencies]`) are built without features,
  unless another crate enables them, as crate2nix only resolves the features for
  the target. This isn't limited to macros that you build directly.

## Crates in both roles

crate2nix builds a crate that is both a normal dependency and a build-time
dependency once, if both uses get the same features and flags. A
`buildPlatform` setting for such a crate makes a second derivation of it, and of
every crate used in both roles that depends on it. For the target, only the
crates that use these during their build (as build dependencies or proc-macros),
and the crates that depend on those, get new derivations; all others stay the
same (same store paths).

A `targetPlatform` setting makes a second derivation in the same way. There, the
one that runs during the build stays the same, and the crate for the target and
the crates for the target that depend on it get new derivations.

If settings make two derivations of a crate, use [crate2nix's
`buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/): nixpkgs' can give
both copies the same hash and file name, and `rustc` can then fail (e.g. with
error E0460, "found possibly newer version of crate") or pick the wrong one.

Cargo's profiles decide between a package setting and `build-override`
by a fixed order (`[profile.*.package.<name>]` wins). Here, a setting for
the crate and one for the role that disagree are a conflict that the user
decides with a priority, see [Merging](/crate2nix/90_reference/40_crate2nix_config_semantics/#merging).
