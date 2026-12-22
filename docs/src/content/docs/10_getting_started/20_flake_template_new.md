---
title: Rust Project via Flake Template
description: How to create a new rust project using crate2nix via flakes.
---

* *️⃣ Uses [nix flakes](https://zero-to-nix.com/concepts/flakes).
* ✅ No need to install `crate2nix`.
* ✅ Builds your crates with the rust version specified in `rust-toolchain.toml`,
  without replacing the `rustc` of nixpkgs.
* ✅ Runs your tests and clippy as flake checks.
* ✅ Doesn't need [import from derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation):
  you check in the generated `Cargo.nix`, and a flake check fails if it is out of date.

The template is the [recommended setup](/crate2nix/10_getting_started/10_recommended_setup/)
with rust-overlay. That page explains it, and shows the `flake.nix` for fenix.

Call this in your project directory:

```bash title="Add flake.nix and other files to your project"
nix flake init --template github:nix-community/crate2nix
```

If the directory is empty, it will also create a hello world stub. It works for a
single package and for a workspace, with a top-level `Cargo.toml` and `Cargo.lock`.

In an existing project:

* `nix flake init` keeps your files. It reports them as conflicts and ends with an error,
  which is fine.
* Delete the stub `src/main.rs` if you had none.
* If you had no `Cargo.lock`, run `nix develop -c cargo generate-lockfile` after the
  `git add .` below, since the one from the template is for the stub.
* Add `/result*` to your `.gitignore`, the links that `nix build` creates.

## The size of `flake.lock`

Your `flake.lock` will have about 15 inputs, though `flake.nix` declares only four:
it also locks the inputs of crate2nix's own flake, which are mostly for its
development and tests (more versions of nixpkgs, devshell, git-hooks, cachix). Recent
versions of Nix only download the inputs that your build evaluates, so this costs
little beyond a long lock file to review. `nix flake archive` does download all of
them.

crate2nix's own nixpkgs builds the `crate2nix` of your dev shell. To use your
nixpkgs for it instead, add `inputs.nixpkgs.follows = "nixpkgs";` to the `crate2nix`
input, which also drops one nixpkgs from the lock.

## Recommended settings

The template includes a `crate2nix-config.nix` with the recommended settings:

```nix
# crate2nix-config.nix, next to Cargo.nix
{
  # crate2nix's defaults of 0.16, which also enable the tests.
  baseConfig = "0.16";
}
```

See [Base configs](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig) for what
they change. If your project already has a `crate2nix-config.nix`, `nix flake init` keeps
it: add `baseConfig` to it yourself.

## Generating and building

Generate `Cargo.nix`. Flakes only see files that git knows:

```bash title="Generating Cargo.nix"
git init           # if it is no git repository yet
git add .
nix develop -c crate2nix generate
git add Cargo.nix
```

Generate it again whenever `Cargo.lock` or a `Cargo.toml` changes.

Continue to use `cargo`/`rust-analyzer` for a fast developer loop and use
nix to verify your program hermetically with nix locally and in CI:

```bash title="Building project"
nix build
```

```bash title="Running tests and clippy, and checking Cargo.nix"
nix flake check
```

```bash title="Building & running project"
nix run
```

In a workspace with several members, run one with `nix run .#<member>`.

```bash title="Building & running project with arguments"
nix run -- --arg1 x
```
