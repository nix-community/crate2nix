---
title: "Native dependencies and crate overrides"
---

Some crates need native libraries or tools, e.g. openssl. nixpkgs' [default crate
overrides](https://github.com/NixOS/nixpkgs/blob/master/pkgs/build-support/rust/default-crate-overrides.nix)
add them for many popular crates, and crate2nix uses these. For other crates, add
them yourself.

## With crate2nixConfig

Set what a crate needs in `crate2nix-config.nix`, next to `Cargo.nix`:

```nix
# crate2nix-config.nix
{ pkgs, lib, ... }:
{
  crates.funky-things = {
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [
      pkgs.openssl
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.dbus ];
    env.FUNKY_STATIC = "0";
    patches = [ ./funky-things.patch ];
  };
}
```

* `buildInputs`, `nativeBuildInputs` and options for `rustc` are added to those of
  nixpkgs' crate overrides. If nixpkgs' override of the crate also sets another
  attribute, e.g. `extraLinkFlags` or the same environment variable, nixpkgs' value
  wins without a warning: use a [crate override](#with-crate-overrides) then. See
  [Merging](/crate2nix/90_reference/40_crate2nix_config_semantics/#merging).
* `pkgs` is the package set that the crate is built with, also when
  cross-compiling: build dependencies and proc-macros get the inputs of the build
  platform.
* `allCrates`, `localCrates` and `dependencyCrates` set the same options for many
  crates, e.g. extra options for `rustc`.

See [crate2nixConfig](/crate2nix/30_building/20_crate2nix_config/) for all options. To
get the same inputs and variables for cargo, see [Development
shell](/crate2nix/30_building/60_dev_shell/).

## With crate overrides

Crate overrides still work, and you can use both. You need one to change what
nixpkgs' crate override of the same crate sets, since crate overrides apply after
crate2nixConfig. They are also useful if you share them with other users of
`buildRustCrate`.

A crate override is a function from the attributes of a crate to those that it
replaces. For example, nixpkgs' override of `libsqlite3-sys` sets an environment
variable to link nixpkgs' SQLite. To compile the SQLite that comes with the crate
(its feature `bundled`) instead:

```nix
# crate2nix-config.nix
{ pkgs, ... }:
{
  defaultCrateOverrides = pkgs.defaultCrateOverrides // {
    libsqlite3-sys =
      attrs:
      pkgs.defaultCrateOverrides.libsqlite3-sys attrs
      // {
        LIBSQLITE3_SYS_USE_PKG_CONFIG = "0";
      };
  };
}
```

Call nixpkgs' override of the crate first, as here, if there is one. Yours replaces it,
so its inputs would be missing otherwise.

When cross-compiling, all crates get the overrides from this option, with the
inputs for the target, also build dependencies and proc-macros, which need those of the
build platform. If these have native dependencies, set `buildRustCrateForPkgs` instead.
crate2nix calls it with the package set of each platform:

```nix
# crate2nix-config.nix
{
  buildRustCrateForPkgs =
    pkgs:
    pkgs.buildRustCrate.override {
      defaultCrateOverrides = pkgs.defaultCrateOverrides // {
        libsqlite3-sys =
          attrs:
          pkgs.defaultCrateOverrides.libsqlite3-sys attrs
          // {
            LIBSQLITE3_SYS_USE_PKG_CONFIG = "0";
          };
      };
    };
}
```

`crateOverrides` are a feature of the underlying [`buildRustCrate` support in
NixOS](https://nixos.org/manual/nixpkgs/stable/#compiling-rust-crates-using-nix-instead-of-cargo)
that crate2nix uses.

## Replacing the source of a git dependency

The source of a git dependency is its whole repository, and `workspace_member`
says in which directory the crate is, e.g. `"lib1"`. A crate override (or
`overrideBuildRustCrateArgs` of crate2nixConfig) that replaces `src` without
setting `workspace_member`, e.g. with the crate's own directory
(`lib1 = attrs: { src = "${attrs.src}/lib1"; };`), gets
`workspace_member = null`, so `buildRustCrate` searches the new `src` for the
crate; set `workspace_member` in the override to choose the directory yourself.
