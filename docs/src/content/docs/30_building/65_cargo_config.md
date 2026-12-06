---
title: .cargo/config.toml
---

Cargo reads configuration from `.cargo/config.toml` files, e.g. `rustflags`
for a target or environment variables for the build. crate2nix can apply the
settings that affect how crates are built. It doesn't do so by default, since
that would change the builds of existing projects, e.g. with `rustflags` meant
only for local development such as `-C target-cpu=native`. Turn it on with
`dotCargoConfig = true`:

```toml
# .cargo/config.toml
[build]
rustflags = ["--cfg", "tokio_unstable"]

[target.'cfg(target_os = "linux")']
rustflags = ["-C", "target-cpu=x86-64-v3"]

[env]
OPENSSL_NO_VENDOR = "1"
```

```nix
pkgs.callPackage ./Cargo.nix {
  dotCargoConfig = true;
}
```

| `dotCargoConfig` | Effect                                                                                                   |
| :--------------- | :------------------------------------------------------------------------------------------------------- |
| `null` (default) | not applied; if the workspace root has a `.cargo/config.toml` with supported settings, a warning says so |
| `true`           | read `.cargo/config.toml` from the source when evaluating, and apply it                                  |
| `false`          | not applied, without the warning                                                                         |
| an attribute set | apply these settings instead, with the structure of `.cargo/config.toml`                                 |

Applying `.cargo/config.toml` may become the default in a future release, as
it is with cargo; the warning for `null` announces that. Set `true` or `false`
to make your choice explicit.

`dotCargoConfig` is about cargo's `.cargo/config.toml`; don't confuse it with
[`crateConfig`](/crate2nix/30_building/35_crate_config/), which adds
`buildRustCrate` arguments to every crate.

## Which files are read

With `dotCargoConfig = true`, crate2nix reads the `.cargo/config.toml` (and legacy
`.cargo/config`) files in the workspace root and its parent directories, as far
as they are part of the source that `Cargo.nix` builds from, and merges them
like cargo does, the innermost file winning. They are read with
`builtins.fromTOML` when evaluating, so changing them doesn't require
regenerating `Cargo.nix`.

With `dotCargoConfig = true`, `Cargo.nix` reads the directories that
`crate2nix generate` records in it, relative to it: the workspace root and its
parents up to the root of the git repository that contains the workspace. Without a git repository, it goes up to the directory
of `Cargo.nix` if that contains the workspace, as with
[`generatedCargoNix`](/crate2nix/20_generating/20_auto_generating/), and
otherwise reads only the workspace root. So whether the source is a git
checkout when generating can change which directories `Cargo.nix` lists.
When `Cargo.nix` is evaluated from a store copy of only part of that git
repository (e.g. a `path:` flake, a sub-repository published out of a
monorepo, or `import "${builtins.path { path = ./.; }}/Cargo.nix"`), only the
listed directories within that copy are read. A checkout outside the store,
e.g. of such a sub-repository, still reads all listed directories, also those
above it.

`dotCargoConfig = null` reads only the file in the workspace root, for its
warning, not those in parent directories.

Not read, because the build must not depend on the machine that builds it:

* `$CARGO_HOME/config.toml`,
* `CARGO_*` and `RUSTFLAGS` environment variables,
* `--config` command line arguments.

## Supported settings

| Setting                     | Effect                                                                            |
| :-------------------------- | :-------------------------------------------------------------------------------- |
| `build.rustflags`           | appended to the `rustc` flags of every crate built for the host platform          |
| `target.<triple>.rustflags` | as above, only for crates built for that target                                   |
| `target.'cfg(…)'.rustflags` | as above, only for targets matching the `cfg` expression                          |
| `[env]`                     | environment variables for all crate builds (including build scripts)              |
| `[profile.*]`               | merged into the [profiles](/crate2nix/30_building/60_profiles/) from `Cargo.toml` |

Settings that cargo already uses while `crate2nix generate` runs
`cargo metadata` work as before: `[source]` replacements and vendoring,
`[registries]`, `[patch]` and `[net]`.

### rustflags precedence

crate2nix follows cargo's rules: if any `target.<triple>.rustflags` or
matching `target.'cfg(…)'.rustflags` exist, they are used and
`build.rustflags` is ignored; the matching target entries are concatenated.
`cfg` expressions are evaluated at Nix evaluation time for the host platform,
with the same logic that crate2nix uses for platform-specific dependencies, so
one `Cargo.nix` works for all platforms.

Like cargo with `--target`, rustflags aren't applied to build scripts and
proc-macros when cross-compiling. Without cross-compilation they are, as with
a plain `cargo build`.

`target_feature` in `cfg(…)` only matches the features in the `targetFeatures`
argument of `Cargo.nix`, not the ones the target enables by default, as for
dependencies.

`buildRustCrate` passes the flags to `rustc` through its shell scripts.
crate2nix supports flags made of letters, digits, `_ . , : = + / @ % ^ -` and
`"`, `$`, `` ` ``, `\`, e.g. `--cfg 'getrandom_backend="wasm_js"'`. Any other
character, e.g. whitespace, `'`, `(` or `*` (as in
`--check-cfg=cfg(tokio_unstable)`), is an evaluation error.

### `[env]`

```toml
[env]
PROTOC_NO_VENDOR = "1"
SQLX_OFFLINE = { value = "true", force = true }
```

The variables are set in the derivation of every crate, overriding variables
from the environment of `buildRustCrate` only with `force = true`, as with
cargo. `relative = true` isn't supported, since there is no stable absolute
path to resolve the value against; such entries are skipped with a warning.

## Ignored settings

These settings have no effect on crate2nix builds; with `dotCargoConfig = true`
(or an attribute set), evaluating prints a warning if it finds them:

* `build.target`: use nixpkgs' cross-compilation (`crossSystem`,
  `pkgsCross`) instead.
* `target.<triple>.linker`, `target.<triple>.runner`: the linker comes from
  the stdenv.
* `target.<triple>.<links>` overrides of build scripts: use
  [crate overrides](/crate2nix/30_building/30_crateoverrides/).
* `alias`, `build.jobs`, `build.target-dir`, `build.incremental`, `[term]`,
  `[http]`, `[install]`.
* `build.rustdocflags` and `target.<triple>.rustdocflags`: crate2nix doesn't
  apply them yet.

Other settings, e.g. `[unstable]` or `build.rustc-wrapper`, are ignored
without a warning.

With `dotCargoConfig = null`, crate2nix doesn't parse the file in the workspace
root: the warning is printed if it mentions `rustflags`, or has an `[env]` or
(except in JSON mode) a `[profile.*]` table.

## Overriding it

Instead of `true`, `dotCargoConfig` takes the settings themselves, with the
structure of `.cargo/config.toml` as parsed by `builtins.fromTOML`:

```nix
pkgs.callPackage ./Cargo.nix {
  dotCargoConfig = {
    build.rustflags = [ "-C" "target-cpu=native" ];
  };
}
```

To change single settings of the project's configuration, merge them yourself:

```nix
pkgs.callPackage ./Cargo.nix {
  dotCargoConfig = pkgs.lib.recursiveUpdate
    (builtins.fromTOML (builtins.readFile ./.cargo/config.toml))
    { env.OPENSSL_NO_VENDOR = "0"; };
}
```

## Interactions

* [`crateConfig`](/crate2nix/30_building/35_crate_config/) and
  [`crateOverrides`](/crate2nix/30_building/30_crateoverrides/): the rustflags
  come before their `extraRustcOpts`, so these win. `crateConfig` appends its
  `extraRustcOpts`; a crate override replaces them unless it appends to
  `attrs.extraRustcOpts`, and so drops the rustflags.
* `[env]` variables are exported in a setup hook before the crate is
  configured, so variables that the derivation already sets (e.g. through
  `crateConfig` or a crate override) win unless `force = true`.
* `targetFeatures` and `extraTargetFlags` are added in addition.
* [Doctests](/crate2nix/30_building/40_tests/#doctests): like cargo, rustdoc
  gets the `[env]` variables, but not the rustflags.
* `-C prefer-dynamic` and other flags that change how crates link work as
  long as `buildRustCrate` can handle the result; crate2nix doesn't check
  that.
* [Profiles](/crate2nix/30_building/60_profiles/): `[profile.*]` is merged
  over the profiles from `Cargo.toml` one setting at a time, and
  `cargoProfiles` over that. Like `cargoProfiles`, `[profile.*]` settings
  turn profiles on unless
  [`applyCargoProfiles`](/crate2nix/30_building/60_profiles/#applycargoprofiles)
  is `false`. The rustflags come after the profile's flags.
  Unlike with cargo, changes to a profile don't reach the profiles of
  `Cargo.toml` that inherit from it, since `crate2nix generate` already
  resolved their `inherits`.
* JSON mode: `lib/build-from-json.nix` takes the same `dotCargoConfig`
  argument. It reads only `<src>/.cargo/config.toml`, the workspace root,
  doesn't apply `[profile.*]` (it warns if it finds it), and evaluates `cfg(…)`
  keys like the `target` of dependencies in JSON mode, which supports fewer
  `cfg` keys than `Cargo.nix`.
