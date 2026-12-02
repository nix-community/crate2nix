---
title: .cargo/config.toml
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet. This page documents a proposed API for
[#338](https://github.com/nix-community/crate2nix/issues/338). Feedback welcome
on the issue.
:::

Cargo reads configuration from `.cargo/config.toml` files, e.g. `rustflags`
for a target or environment variables for the build. crate2nix reads the
project's configuration at generation time and applies the settings that
affect how crates are built.

```toml
# .cargo/config.toml
[build]
rustflags = ["--cfg", "tokio_unstable"]

[target.'cfg(target_os = "linux")']
rustflags = ["-C", "target-cpu=x86-64-v3"]

[env]
OPENSSL_NO_VENDOR = "1"
```

```bash
crate2nix generate
nix build -f Cargo.nix rootCrate.build
```

## Which files are read

`crate2nix generate` reads the `.cargo/config.toml` (and legacy
`.cargo/config`) files in the directory of the workspace's `Cargo.toml` and
its parent directories, and merges them like cargo does, the innermost file
winning.

Not read, because the build must not depend on the machine that generated
`Cargo.nix`:

* `$CARGO_HOME/config.toml`,
* `CARGO_*` and `RUSTFLAGS` environment variables,
* `--config` command line arguments.

## Supported settings

| Setting                                        | Effect                                                                                                                              |
| :--------------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------- |
| `build.rustflags`                              | appended to the `rustc` flags of every crate built for the host platform                                                            |
| `target.<triple>.rustflags`                    | as above, only for crates built for that target                                                                                     |
| `target.'cfg(…)'.rustflags`                    | as above, only for targets matching the `cfg` expression                                                                            |
| `build.rustdocflags`                           | passed to `rustdoc` for [API docs](/crate2nix/30_building/55_api_docs/) and [doctests](/crate2nix/30_building/40_tests/#doctests) |
| `[env]`                                        | environment variables for all crate builds (including build scripts)                                                                |
| `[profile.*]`                                  | merged into the [profiles](/crate2nix/30_building/60_profiles/) from `Cargo.toml`                                                   |
| `[unstable] build-std`, `build-std-features`   | default for [`buildStd`](/crate2nix/35_toolchains/30_build_std/)                                                                    |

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

These settings have no effect on crate2nix builds, `crate2nix generate` prints
a warning if it finds them:

* `build.target`: use nixpkgs' cross-compilation (`crossSystem`,
  `pkgsCross`) instead.
* `target.<triple>.linker`, `target.<triple>.runner`: the linker comes from
  the stdenv.
* `target.<triple>.<links>` overrides of build scripts: use
  [crate overrides](/crate2nix/30_building/30_crateoverrides/).
* `alias`, `build.jobs`, `build.target-dir`, `build.incremental`, `[term]`,
  `[http]`, `[install]`.

## Turning it off or overriding it

The settings end up in `Cargo.nix` as the default of the `cargoConfig`
argument. To build without them, or with different ones:

```nix
pkgs.callPackage ./Cargo.nix {
  cargoConfig = { };   # ignore .cargo/config.toml
}
```

```nix
pkgs.callPackage ./Cargo.nix {
  cargoConfig = {
    build.rustflags = [ "-C" "target-cpu=native" ];
  };
}
```

`cargoConfig` has the structure of `.cargo/config.toml`, as parsed by
`builtins.fromTOML`, after merging the files.

## Interactions

* [`crateOverrides`](/crate2nix/30_building/30_crateoverrides/): the rustflags
  are added before `extraRustcOpts` of overrides, so overrides win.
* `targetFeatures` and `extraTargetFlags` are added in addition.
* `-C prefer-dynamic` and other flags that change how crates link work as
  long as `buildRustCrate` can handle the result; crate2nix doesn't check
  that.
* JSON mode: the resolved settings are part of the JSON output.

## Open questions / alternatives

* Default: apply `.cargo/config.toml` by default (like cargo) or only with
  `crate2nix generate --cargo-config`? Applying it by default changes the
  build of existing projects that have rustflags meant only for local
  development (e.g. `-C target-cpu=native`, which also makes builds impure in
  effect).
* Should `cargoConfig` be read at evaluation time from the source
  (`builtins.fromTOML`) instead of being embedded at generation time? That
  avoids regenerating after config changes but needs the file at evaluation
  time.
* Should `RUSTFLAGS` from the environment of `crate2nix generate` be recorded
  (opt-in), for people who set flags in their dev shell?
