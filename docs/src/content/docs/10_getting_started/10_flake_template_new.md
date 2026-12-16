---
title: Rust Project via Flake Template
description: How to create a new rust project using crate2nix via flakes.
sidebar:
  badge: { text: 'Experimental', variant: 'caution' }
---

* *️⃣ Uses [nix flakes](https://zero-to-nix.com/concepts/flakes).
* ✅ No need to install `crate2nix`.
* ✅ Builds your crates with the rust version specified in `rust-toolchain.toml`,
  without replacing the `rustc` of nixpkgs.
* ✅ Runs your tests and clippy as flake checks.
* ✅ Doesn't need [import from derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation):
  you check in the generated `Cargo.nix`, and a flake check fails if it is out of date.

The template is the [recommended setup](/crate2nix/10_getting_started/40_recommended_setup/)
with rust-overlay. That page explains it, and shows the `flake.nix` for fenix.

Call this in your project directory:

```bash title="Add flake.nix and other files to your project"
nix flake init --template github:nix-community/crate2nix
```

If the directory is empty, it will also create a hello world stub. It works for a
single package and for a workspace, with a top-level `Cargo.toml` and `Cargo.lock`.

In an existing project, `nix flake init` keeps your files, and reports them as conflicts.
Delete the files of the stub that you don't need, e.g. `src/main.rs` in a workspace.

Then generate `Cargo.nix`. Flakes only see files that git knows:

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

```bash title="Building & running project with arguments"
nix run -- --arg1 x
```
