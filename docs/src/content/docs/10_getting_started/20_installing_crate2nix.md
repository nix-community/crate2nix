---
title: Installing crate2nix
---

Know what you are doing and want a stable version?
Just use the version from [nixpkgs](https://search.nixos.org/packages?channel=unstable&show=crate2nix&from=0&size=50&sort=relevance&type=packages&query=crate2nix).

:::note

New to nix? [Install nix first](https://github.com/DeterminateSystems/nix-installer).

:::

## Flake-enabled nix

```bash title="Install from nixpkgs in user profile (recommended)"
nix profile install nixpkgs#crate2nix
crate2nix help
```

```bash title="Install latest development version"
nix profile install github:nix-community/crate2nix
crate2nix help
```

## Traditional (non-flake)

```bash title="Install from nixpkgs (recommended)"
nix-channel --update # if you wish
nix-env -i -f '<nixpkgs>' -A crate2nix
```

```bash title="Install latest development version"
nix-env -i -f https://github.com/nix-community/crate2nix/tarball/master
```

## Recommended settings

Before you [generate `Cargo.nix`](/crate2nix/20_generating/10_generating/), add this file
to your project:

```nix
# crate2nix-config.nix, next to Cargo.nix
{
  # crate2nix's defaults of 0.16, which also enable the tests.
  baseConfig = "0.16";
}
```

It opts into crate2nix's newer defaults, see [Base configs](/crate2nix/30_building/36_crate2nix_config/#base-configs-baseconfig).

`baseConfig` needs crate2nix 0.16, which is not released yet: generate `Cargo.nix` with
the development version. A `Cargo.nix` of crate2nix 0.15, e.g. from nixpkgs, ignores
`crate2nix-config.nix`. To generate with the development version:

```bash
nix run github:nix-community/crate2nix -- generate
```
