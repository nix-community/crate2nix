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

* Inputs and flags are added to those of nixpkgs' crate overrides, see
  [Merging](/crate2nix/30_building/36_crate2nix_config/#merging).
* `pkgs` is the package set that the crate is built with, also when
  cross-compiling: build dependencies and proc-macros get the inputs of the build
  platform.
* `allCrates`, `localCrates` and `dependencyCrates` set the same options for many
  crates, e.g. extra options for `rustc`.

See [crate2nixConfig](/crate2nix/30_building/36_crate2nix_config/) for all options.

## With crate overrides

Crate overrides still work, and you can use both. You need one to change an
attribute that nixpkgs' crate override of the same crate sets (other than
`buildInputs`, `nativeBuildInputs` and the options for `rustc`), since crate
overrides apply after crate2nixConfig. They are also useful if you share them with
other users of `buildRustCrate`.

A crate override is a function from the attributes of a crate to those that it
replaces:

```nix
let
  customBuildRustCrateForPkgs = pkgs: pkgs.buildRustCrate.override {
    defaultCrateOverrides = pkgs.defaultCrateOverrides // {
      funky-things = attrs: {
        buildInputs = [ pkgs.openssl ];
      };
    };
  };
  generatedBuild = callPackage ./Cargo.nix {
    buildRustCrateForPkgs = customBuildRustCrateForPkgs;
  };
in generatedBuild.rootCrate.build
```

When cross-compiling, `buildRustCrateForPkgs` is called with the package set
of each platform that crates are built for: with `pkgs.buildPackages` for
build dependencies, proc-macros and their dependencies, and with `pkgs` for
the others. So take the inputs of an override from the `pkgs` argument of
`buildRustCrateForPkgs`, as above, so that each crate gets them for its own
platform.

`crateOverrides` are a feature of the underlying [`buildRustCrate` support in
NixOS](https://nixos.org/manual/nixpkgs/stable/#compiling-rust-crates-using-nix-instead-of-cargo)
that crate2nix uses.

## Replacing the source of a git dependency

The source of a git dependency is its whole repository, and `workspace_member`
says in which directory the crate is, e.g. `"lib1"`. A crate override (or
`overrideBuildRustCrateArgs` of crate2nixConfig) that replaces `src` without setting
`workspace_member`, e.g. with the crate's own directory (`lib1 = attrs: { src = "${attrs.src}/lib1"; };`), gets `workspace_member =
null`, so `buildRustCrate` searches the new `src` for the crate; set
`workspace_member` in the override to choose the directory yourself. This
also holds for the crate overrides of a custom `buildRustCrateForPkgs`, e.g.
`pkgs: pkgs.buildRustCrate.override { defaultCrateOverrides = ...; }`.
