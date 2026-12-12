---
title: "Settings for all crates: crateConfig"
---

:::caution[Deprecated]
`crateConfig` and `crate-config.nix` are deprecated and will be removed after
crate2nix 0.16; using them prints a warning. Use
[`crate2nixConfig`](/crate2nix/30_building/36_crate2nix_config/) instead,
which configures single crates as well as all of them, merges lists instead
of replacing them, and validates its settings. See
[Migrating to crate2nixConfig](#migrating-to-crate2nixconfig).
:::

The `crateConfig` argument of the generated `Cargo.nix` adds
[`buildRustCrate`](https://nixos.org/manual/nixpkgs/stable/#compiling-rust-crates-using-nix-instead-of-cargo)
arguments to every crate that it builds, your own crates as well as all
dependencies, build dependencies and proc-macros. Use it for settings that
`buildRustCrate` only accepts per crate, e.g. extra `rustc` options or the
number of codegen units:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    crateConfig = {
      # Debug info in release builds.
      extraRustcOpts = [ "-C" "debuginfo=1" ];
      codegenUnits = 16;
    };
  };
in cargoNix.rootCrate.build
```

## Flags and inputs are appended

These lists in `crateConfig` are appended to the ones that crate2nix passes to
`buildRustCrate` (e.g. the flags of the
[cargo profile](/crate2nix/30_building/60_profiles/) or the
`-C target-feature=...` option for the `targetFeatures` argument), so that
their flags win:

* `extraRustcOpts`
* `extraRustcOptsForBuildRs`
* `extraLinkFlags`
* `buildInputs`
* `nativeBuildInputs`
* `propagatedBuildInputs`

Any other value, including other lists such as `features` or `crateBin`,
replaces the one crate2nix passes, like with `//`.

## Crates built for the build platform

`crateConfig` applies to all crates, including build scripts' dependencies and
proc-macros (and their dependencies), which are built for and run on the build
platform. Options specific to the target CPU, such as
`-C target-cpu=native` or `-C target-feature=...`, therefore also reach them,
like the `targetFeatures` argument does. That is harmless when building for
the machine you build on, but not when cross-compiling.

## Different settings per crate

`crateConfig` can also be a function. It gets the `buildRustCrate` arguments
of a crate, e.g. `crateName`, `version`, `edition` and `features`, and returns
the attributes to add for it:

```nix
pkgs.callPackage ./Cargo.nix {
  crateConfig = crate: {
    extraRustcOpts = [ "-C" "debuginfo=1" ]
      ++ lib.optionals (crate.crateName == "my_app") [ "--cfg" "my_app_extra" ];
  };
}
```

## JSON mode

`lib/build-from-json.nix`, which builds the output of
`crate2nix generate --format json`, takes a `crateConfig` argument, too, an
attribute set or a function, merged in the same way. It does not read a
`crate-config.nix`. The function form gets the `buildRustCrate` arguments
that JSON mode passes, which lack some that `Cargo.nix` passes, e.g.
`release` and `extraRustcOpts`: use `crate.release or true` and
`crate.extraRustcOpts or [ ]` in a function for both modes.

## crate-config.nix

If you do not pass `crateConfig`, the generated `Cargo.nix` uses the contents
of a `crate-config.nix` file next to it, if there is one. If that file contains
a function, it is called with `pkgs.callPackage`, so it can ask for packages
and return either an attribute set or a per-crate function:

```nix
# crate-config.nix
{ lib }:
crate: {
  extraRustcOpts = [ "-C" "debuginfo=1" ]
    ++ lib.optionals (crate.crateName == "my_app") [ "--cfg" "my_app_extra" ];
}
```

A file with a plain attribute set works, too. A function whose argument is not
a set of packages, like `crate: { ... }`, does not: `pkgs.callPackage` would
call it with an empty set instead of the crate. Wrap it like in the example
above (`{ }: crate: { ... }`).

With [`generatedCargoNix`](/crate2nix/20_generating/20_auto_generating/) from
`tools.nix`, the `Cargo.nix` is generated into the root of `src`, so put
`crate-config.nix` there (next to `Cargo.toml`, unless you pass a `cargoToml`
in a subdirectory).

## Workspace-hack crates

[cargo-hakari](https://docs.rs/cargo-hakari) adds a "workspace-hack" crate to
a workspace. It has no code of its own, only dependencies on many crates of
the workspace's dependency graph, with the features that any member enables,
and all members depend on it. For cargo, that makes every member build its
dependencies with the same features.

crate2nix has already resolved the features of every crate when it calls
`buildRustCrate`, taking the workspace-hack's dependencies into account. The
workspace-hack's own dependencies add nothing to that, but through them every
member depends on all crates that the workspace-hack depends on, also those
that the member does not use, so building one member builds all of them.
Drop them with `crateConfig`:

```nix
pkgs.callPackage ./Cargo.nix {
  crateConfig = crate: lib.optionalAttrs (crate.crateName == "workspace-hack") {
    dependencies = [ ];
    buildDependencies = [ ];
  };
}
```

Use the name of your workspace-hack crate. The features of the other crates
stay the ones resolved with the workspace-hack's dependencies.

To build each dependency only once for all members, also consider
[`featureUnification = "workspace"`](/crate2nix/30_building/25_feature_unification/).

## crateConfig and crate overrides

[Crate overrides](/crate2nix/30_building/30_crateoverrides/) and `crateConfig` both change the
arguments of `buildRustCrate`, but:

* Crate overrides apply to the crates whose names you list.
  `crateConfig` applies to all crates; use a function to pick crates.
* The attributes a crate override returns replace the crate's attributes, so
  an override that sets `extraRustcOpts` has to append to
  `attrs.extraRustcOpts` itself. `crateConfig` appends flags and inputs.
* Crate overrides are applied by `buildRustCrate`, after `crateConfig`: they
  see, and can still change, the attributes that `crateConfig` set.
* `crateConfig` is an argument of `Cargo.nix`. Crate overrides are configured
  through `defaultCrateOverrides`, either as the `Cargo.nix` argument or via
  `buildRustCrateForPkgs`.

## Limitations

crate2nix resolves dependencies and features before it calls
`buildRustCrate`, so `crateConfig` cannot change the features of crates.
Setting `dependencies` or `features` replaces what is passed to that one
crate's `buildRustCrate`; all other crates keep the features resolved for
them. `.cargo/config.toml` settings such as `rustflags` are not read, but you
can translate them into `crateConfig`. For the settings of cargo profiles, see
[Cargo profiles](/crate2nix/30_building/60_profiles/).

The function form gets the same arguments for crates built for the build
platform as for those built for the host platform, so it cannot give them
different settings yet.

## Migrating to crate2nixConfig

`crateConfig` keeps working unchanged until it is removed, applied before
`crate2nixConfig`. The same settings in
[`crate2nixConfig`](/crate2nix/30_building/36_crate2nix_config/):

| `crateConfig`                                               | `crate2nixConfig`                                                                  |
| :---------------------------------------------------------- | :--------------------------------------------------------------------------------- |
| `{ extraRustcOpts = [ … ]; }` (also the other lists)        | `allCrates.extraRustcOpts = [ … ];`                                                |
| `attrs: lib.optionalAttrs (attrs.crateName == "foo") { … }` | `crates.foo = { … };`                                                              |
| settings for your own crates only                           | `localCrates = { … };`                                                             |
| `codegenUnits = 16;`                                        | `cargoProfiles.release.codegen-units = 16;`                                        |
| a workspace-hack stub (`dependencies = [ ];` …)             | `crates.workspace-hack.dropDependencies = true;`                                   |
| any other `buildRustCrate` argument                         | `allCrates.overrideBuildRustCrateArgs = attrs: { … };`                             |
| `crate-config.nix` next to `Cargo.nix`                      | `crate2nix-config.nix` with a module, e.g. `{ pkgs, ... }: { allCrates = { … }; }` |

In JSON mode, `lib/build-from-json.nix` takes `crate2nixConfig` and
`crate2nixConfigFile` the same way.
