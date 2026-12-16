---
title: Recommended setup
description: A flake for a Rust project or workspace with its own toolchain, tests and clippy.
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

This setup is a good default for a project or workspace in a flake:

* your own Rust toolchain, from `rust-toolchain.toml`, for the crates, the checks
  and the dev shell,
* crates built like cargo would: profiles, `.cargo/config.toml`, `[lints]`,
  and features unified in the workspace,
* a package for each workspace member, and its tests and clippy as separate
  flake checks,
* works for cross-compilation.

## Files

`flake.nix`:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    crate2nix.url = "github:nix-community/crate2nix";
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      imports = [ inputs.crate2nix.flakeModules.default ];

      perSystem =
        { system, pkgs, ... }:
        {
          crate2nix = {
            cargoNix = ./Cargo.nix;
            config = {
              toolchain = {
                file = ./rust-toolchain.toml;
                rustOverlay = inputs.rust-overlay;
              };
              # For the clippy checks.
              buildRustCrateForPkgs = inputs.crate2nix.lib.buildRustCrateForPkgs;
            };
            packages.enable = true;
            checks.enable = true;
          };

          devShells.default = pkgs.mkShell {
            packages = [
              ((inputs.rust-overlay.lib.mkRustBin { } pkgs).fromRustupToolchainFile ./rust-toolchain.toml)
              inputs.crate2nix.packages.${system}.default
            ];
          };
        };
    };
}
```

`crate2nix-config.nix`, next to `Cargo.nix`:

```nix
{
  # crate2nix's defaults of 0.16, which also enable the tests.
  baseConfig = "0.16";
  localCrates.checks.clippy.enable = true;
}
```

`rust-toolchain.toml`:

```toml
[toolchain]
channel = "stable"
components = ["clippy", "rustfmt"]
```

Generate `Cargo.nix` in the dev shell, again whenever `Cargo.lock` or a
`Cargo.toml` changes, and check it in:

```bash
nix develop -c crate2nix generate
git add Cargo.nix crate2nix-config.nix flake.nix rust-toolchain.toml
nix build          # the root crate or all members
nix flake check    # tests and clippy
```

## Why this way

* **nixpkgs' `rustc` stays as it is.** Replacing it in an overlay [rebuilds or
  breaks](/crate2nix/35_toolchains/10_custom_toolchains/#dont-replace-rustc-in-an-overlay)
  other packages. Only the crates use your toolchain.
* **[`toolchain`](/crate2nix/30_building/36_crate2nix_config/#rust-toolchain)** gives
  crate2nix the right compiler for cross-compilation, too.
* **crate2nix's `buildRustCrate`**, [its variant of
  nixpkgs'](/crate2nix/30_building/50_build_rust_crate/), is needed for clippy and
  doctests. The crates are rebuilt for your toolchain anyway.
* **`Cargo.nix` is checked in.** Nix then evaluates it without [import from
  derivation](/crate2nix/20_generating/20_auto_generating/), which is faster and
  works everywhere.
* **Settings are in `crate2nix-config.nix`**, so that they also apply to
  `nix build -f Cargo.nix` and to other flakes that import your `Cargo.nix`. Only what
  needs flake inputs is in the flake.

## Without flake-parts

Pass the same config to `Cargo.nix`:

```nix
cargoNix = pkgs.callPackage ./Cargo.nix {
  crate2nixConfig = {
    toolchain = {
      file = ./rust-toolchain.toml;
      rustOverlay = rust-overlay;
    };
    buildRustCrateForPkgs = crate2nix.lib.buildRustCrateForPkgs;
  };
};
```

Then use `cargoNix.workspaceMembers.<name>.build` (or `cargoNix.rootCrate.build`) as
packages and `cargoNix.checks` as checks.

## Several projects

Use one nixpkgs and one toolchain for all projects, e.g. all projects of a monorepo.
A crate with the same version, features and settings is then built and cached once
for all of them.
