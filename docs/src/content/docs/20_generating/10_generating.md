---
title: Generate Cargo.nix manually
---

* ✅ Does not use [import from derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation)
  feature from Nix which may lead to disabling build parallelism,
* 🛠️ but you need to regenerate `Cargo.nix` whenever you change your dependencies or other config
  affecting `Cargo.lock`.

Disregarding whether you use nix with flakes or without, you might want to generate
your `Cargo.nix` file manually. That way you avoid using the
[import from derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation)
feature from nix which might disable build parallelism.

Here is a simple example which uses all the defaults and will generate a `Cargo.nix` file.

If you [installed crate2nix locally](/crate2nix/10_getting_started/30_installing_crate2nix/):

```bash
# From the project directory with the Cargo.toml.
crate2nix generate
```

If you prefer to run it without installation:

```bash
# From the project directory with the Cargo.toml.
nix run nixpkgs#crate2nix -- generate
```

Here is a more elaborate example that uses `<nixos-unstable>` as the default `pkgs` path
(instead of `<nixpkgs>`) and specifies both the path
to the `Cargo.toml` file (`-f`) and the output (`-o`) file explicitly (usually not needed).

```bash
crate2nix generate \
    -n '<nixos-unstable>' \
    -f /some/project/dir/Cargo.toml \
    -o /some/project/dir/Cargo.nix
```

## Recommended settings

Add a `crate2nix-config.nix` next to `Cargo.nix`, and to git if you use flakes:

```nix
# crate2nix-config.nix, next to Cargo.nix
{
  # crate2nix's defaults of 0.16, which also enable the tests.
  baseConfig = "0.16";
}
```

`Cargo.nix` reads it when Nix evaluates it, so you don't need to generate again after
changing it. It is not part of `crate2nix-generate.json`, the settings of
`crate2nix generate`. See [Base configs](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig)
for what it changes.

`baseConfig` needs crate2nix 0.16, which is not released yet: generate `Cargo.nix` with
the development version. A `Cargo.nix` of crate2nix 0.15, e.g. from nixpkgs, ignores
`crate2nix-config.nix`. To generate with the development version:

```bash
nix run github:nix-community/crate2nix -- generate
```

## Including license and repository information

By default, `Cargo.nix` contains only what is needed to build. If you want to
use it as a source for license reports or SBOM generators, ask `crate2nix` to
also forward each crate's `description`, `license`, `repository` and
`homepage` from its `Cargo.toml`, either on the command line:

```bash
crate2nix generate --crate-metadata
```

or once for the project, in its `crate2nix-generate.json`, the settings of
`crate2nix generate` (it reads `./crate2nix-generate.json` from the directory it
runs in, or the file given with `-c`; `crate2nix.json` is its deprecated name,
still read with a warning):

```json
{
  "crateMetadata": true
}
```

The values then show up in the crate attribute sets in
`(import ./Cargo.nix { }).internal.crates`, e.g. `license = "MIT OR Apache-2.0";`,
and in the output of `crate2nix generate --format json`. With
[`generatedCargoNix`](../20_auto_generating/), pass
`additionalCargoNixArgs = [ "--crate-metadata" ];` or put a
`crate2nix-generate.json` into the source directory.

`buildRustCrate` also passes these values to the compiler as the environment
variables `CARGO_PKG_DESCRIPTION`, `CARGO_PKG_LICENSE`,
`CARGO_PKG_REPOSITORY` and `CARGO_PKG_HOMEPAGE`, as cargo does. Without
`--crate-metadata`, they are empty, so crates that read them with `env!` (e.g.
for a `--help` text) need this option.

Use `crate2nix help` to show all commands and options.

Look at the
[./crate2nix/Cargo.nix](https://github.com/nix-community/crate2nix/blob/master/crate2nix/Cargo.nix)
file of this project for a non-trivial example. (How meta!) It is generated
with `--no-embed-lib`, so it doesn't contain crate2nix's Nix library.

## Controlling `Cargo.lock` updates (`--locked` / `--no-locked`)

By default, `crate2nix generate` passes `--locked` to `cargo metadata`, so it
fails if `Cargo.lock` is missing or out of date. With `--no-locked`, `cargo
metadata` may create or update `Cargo.lock` in your project instead. If both
are given, the last one wins.

## Checking that Cargo.nix is up to date

If you check in `Cargo.nix`, a check in your flake can fail when somebody forgets to
generate it again:

```nix
checks.cargo-nix-up-to-date = crate2nix.tools.${system}.cargoNixUpToDate {
  src = ./.; # the root of the repository
  # cargoNix = "path/to/Cargo.nix";
  # The cargo that you generate with, by default that of nixpkgs:
  # cargo = rustToolchain;
};
```

With [crate2nix's flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts),
`crate2nix.upToDateCheck.enable = true;` is enough.

The check runs the `crate2nix generate` command in the header of `Cargo.nix` again, in the
Nix sandbox, and compares the results. It only depends on the manifests, lock files and
files of crate2nix, so editing a source file doesn't run it again. Some things to know:

* Another version of crate2nix can generate another `Cargo.nix`, so the check can also fail
  after you update crate2nix.
* `Cargo.lock` must be checked in.
* With git dependencies, evaluating the check uses [import from
  derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation). Building
  your crates with the checked-in `Cargo.nix` still doesn't.
* Run `crate2nix generate` with relative paths below the current directory, e.g. in the root
  of the repository.
* It doesn't work with [alternative
  registries](/crate2nix/32_configuring/80_private_registries/), vendored dependencies
  (`cargo vendor`), `sources` in `crate2nix-generate.json` whose `crate2nix-sources` isn't
  checked in, or if a formatter changes `Cargo.nix`.
* It reads every `Cargo.toml` in `src`, also those that cargo wouldn't read, e.g. test
  fixtures. Exclude invalid ones with `lib.fileset.toSource`.
