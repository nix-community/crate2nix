---
title: Development shells
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet. This page documents a proposed API for
[#111](https://github.com/nix-community/crate2nix/issues/111). Feedback welcome
on the issue.
:::

Crates with native dependencies need the same libraries and tools in your
development shell (for `cargo build`, rust-analyzer, ...) as in the Nix build.
Usually you list them twice: in
[crate overrides](/crate2nix/30_building/30_crateoverrides/) for crate2nix and
in `mkShell` for cargo. `cargoNix.devShell` collects them from the crate graph
instead.

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    defaultCrateOverrides = pkgs.defaultCrateOverrides // {
      my_server = attrs: { buildInputs = [ pkgs.postgresql ]; };
    };
  };
in
{
  devShells.default = cargoNix.devShell;
}
```

`devShell` is a `pkgs.mkShell` derivation. To add your own tools, use it as an
input of your shell:

```nix
devShells.default = pkgs.mkShell {
  inputsFrom = [ cargoNix.devShell ];
  packages = [ pkgs.rust-analyzer pkgs.cargo-watch ];
};
```

For a single member, use `cargoNix.workspaceMembers.<name>.devShell`.

## What's in the shell

For every crate in the dependency graph of all workspace members (including
build dependencies and, as tests are built in a dev shell, dev dependencies),
with the features from `rootFeatures` and the overrides from
`defaultCrateOverrides`:

* `buildInputs` and `nativeBuildInputs`, e.g. `openssl`, `pkg-config`,
  `protobuf` from `pkgs.defaultCrateOverrides`,
* the toolchain that `buildRustCrateForPkgs` uses (`rustc`, `cargo`, the C
  compiler),
* environment variables set in crate overrides whose names are all upper case
  (`OPENSSL_NO_VENDOR`, `PROTOC`, `LIBCLANG_PATH`, ...); other attributes of
  the overrides, like `preBuild` or `patches`, are ignored.

With [`featureUnification = "workspace"`](/crate2nix/30_building/25_feature_unification/),
crates are collected with the unified features, so the shell matches what
`cargo build --workspace` needs.

## Semantics

* If two crates set the same environment variable to different values,
  evaluating `devShell` fails with an error naming both crates. Set the
  variable explicitly in your own `mkShell` to resolve it.
* Inputs are deduplicated. Their order follows the dependency order of the
  crates.
* Cross-compilation: `nativeBuildInputs` are for the build platform and
  `buildInputs` for the host platform, as in the crate builds, so
  `pkgsCross.<target>.callPackage ./Cargo.nix { }` gives a shell for cross
  development (with cargo, you still need `--target`).
* Evaluating `devShell` evaluates the overrides of all crates, but builds
  nothing except the inputs themselves.
* JSON mode: `lib/build-from-json.nix` provides the same attributes.

## Open questions / alternatives

* Which crates to collect: all workspace members (current proposal), or only
  the ones that `rootFeatures`/`rootCrate` select?
* Upper case attributes as environment variables is a heuristic (from the
  issue's prototype). Alternative: only `env.*` attributes of overrides, which
  is unambiguous but needs overrides to use `env`.
* Should `devShell` include `rust-analyzer`, `clippy` and `rustfmt` from the
  same toolchain, or leave that to the user?
* Conflicting environment variables: fail (proposal), last one wins, or
  collect them in a list?
