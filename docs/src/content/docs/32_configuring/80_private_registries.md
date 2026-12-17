---
title: Private registries
description: Crates from alternative and private cargo registries.
---

Since 0.15, crate2nix builds crates from [alternative
registries](https://doc.rust-lang.org/cargo/reference/registries.html), e.g.
a private registry of your company, not only from crates.io. You need:

* a [sparse
  index](https://doc.rust-lang.org/cargo/reference/registry-index.html#sparse-protocol),
  i.e. the registry's `index` URL starts with `sparse+`,
* a `Cargo.nix` that you generate with `crate2nix generate` and check in.
  [`generatedCargoNix`](#restrictions) doesn't support alternative
  registries yet.

## Setting it up

Configure the registry for cargo as usual, e.g. in `.cargo/config.toml`:

```toml
[registries.my-registry]
index = "sparse+https://cargo.example.com/index/"
```

and use it in `Cargo.toml`:

```toml
[dependencies]
my-crate = { version = "1.0", registry = "my-registry" }
```

Then run `crate2nix generate` as usual. It needs to download the following:

* `cargo metadata` downloads the index and crates, as with `cargo build`. If
  the registry needs a login, give cargo your token as usual, e.g. with
  `cargo login --registry my-registry` or the
  `CARGO_REGISTRIES_MY_REGISTRY_TOKEN` environment variable.
* crate2nix downloads the registry's `config.json` with `nix-prefetch-url`. It
  writes its hash into `registry-hashes.json` next to `Cargo.nix`, so check that
  file in as well. The crates' hashes are taken from the `checksum`s in
  `Cargo.lock`.

The generated `Cargo.nix` has the registries' URLs and the hashes of their
`config.json`s in its `registries` attribute. When you build, Nix fetches
`config.json` to find out where the registry's crates are downloaded from (its
`dl` field), then fetches the crates from there. Reading `config.json` while
evaluating is [import from
derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation),
so it doesn't work where that is turned off (`allow-import-from-derivation =
false`).

## Registries that need a login

crate2nix has no option for the registry's login. Both `nix-prefetch-url`,
which `crate2nix generate` runs, and the builds of your crates fetch
`config.json` and the crates without a login. A registry that only allows
downloads with a login answers them with `401`. Nix can log in with a
[netrc file](https://nix.dev/manual/nix/stable/command-ref/conf-file.html#conf-netrc-file),
which works if your registry accepts HTTP basic auth (as many hosted registries
do, with your token as password):

```text
# e.g. /etc/nix/netrc, readable only by root
machine cargo.example.com
login my-user
password my-token
```

```text
# /etc/nix/nix.conf
netrc-file = /etc/nix/netrc
```

`nix-prefetch-url` uses it, `pkgs.fetchurl` doesn't. `Cargo.nix` fetches with
its `fetchurl` argument, `pkgs.fetchurl` by default. Pass Nix's built-in
`fetchurl` instead, which reads the netrc file:

```nix
cargoNix = import ./Cargo.nix {
  inherit pkgs;
  # Nix's own fetcher, which logs in with `netrc-file`.
  fetchurl = import <nix/fetchurl.nix>;
};
```

The crates get the same store paths as with `pkgs.fetchurl`. With a Nix daemon
(multi-user installation), the daemon does the downloads, so set `netrc-file`
in its configuration, `/etc/nix/nix.conf`, and restart it. On NixOS, use the
`nix.settings.netrc-file` option.

## Restrictions

* Only sparse indexes work. crate2nix doesn't recognise crates from a registry
  with a git index (`registry+https://…`): it warns `Falling back to local
  directory` and the generated `Cargo.nix` doesn't build them.
* [`generatedCargoNix`](/crate2nix/20_generating/20_auto_generating/) (and tools that
  generate `Cargo.nix` in a Nix build with it) fails with `unknown source type:
  sparse+…` since it only vendors crates from crates.io and git. The same goes
  for the [check that `Cargo.nix` is up to date](/crate2nix/20_generating/10_generating/#checking-that-cargonix-is-up-to-date).
  Generate `Cargo.nix` with `crate2nix generate` and check it in instead.
* `crate2nix generate --format json` writes crates from other registries as if
  they came from crates.io.
