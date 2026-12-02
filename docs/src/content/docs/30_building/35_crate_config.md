---
title: "Settings for all crates: crateConfig"
---

The `crateConfig` argument of the generated `Cargo.nix` adds
[`buildRustCrate`](https://nixos.org/manual/nixpkgs/stable/#compiling-rust-crates-using-nix-instead-of-cargo)
arguments to every crate that it builds, your own crates as well as all
dependencies, build dependencies and proc-macros. Use it for settings that
`buildRustCrate` only accepts per crate, e.g. extra `rustc` options or the
number of codegen units:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    crateConfig = {
      # Debug info in release builds.
      extraRustcOpts = [ "-C" "debuginfo=1" ];
      codegenUnits = 16;
    };
  };
in cargoNix.rootCrate.build
```

## Lists are appended

Lists in `crateConfig`, such as `extraRustcOpts`, `buildInputs` or
`nativeBuildInputs`, are appended to the lists that crate2nix passes to
`buildRustCrate` (e.g. the `-C target-feature=...` option for the
`targetFeatures` argument). Any other value replaces the one crate2nix passes.

## Different settings per crate

`crateConfig` can also be a function. It gets the `buildRustCrate` arguments
of a crate, e.g. `crateName`, `version`, `edition` and `features`, and returns
the attributes to add for it:

```nix
pkgs.callPackage ./Cargo.nix {
  crateConfig = crate: {
    extraRustcOpts = [ "-C" "debuginfo=1" ]
      ++ lib.optionals (crate.crateName == "my_app") [ "--cfg" "my_app_extra" ];
  };
}
```

## crate-config.nix

If you do not pass `crateConfig`, the generated `Cargo.nix` uses the contents
of a `crate-config.nix` file next to it, if there is one. If that file contains
a function, it is called with `pkgs.callPackage`, so it can ask for packages
and return either an attribute set or a per-crate function:

```nix
# crate-config.nix
{ lib, stdenv }:
crate: {
  extraRustcOpts = lib.optionals stdenv.hostPlatform.isx86_64 [
    "-C" "target-feature=+fma,+avx2"
  ];
}
```

A file with a plain attribute set works, too. A function whose argument is not
a set of packages, like `crate: { ... }`, does not: `pkgs.callPackage` would
call it with an empty set instead of the crate. Wrap it like in the example
above (`{ }: crate: { ... }`).

With [`generatedCargoNix`](/crate2nix/20_generating/20_auto_generating/) from
`tools.nix`, put `crate-config.nix` next to your `Cargo.toml`.

## crateConfig and crate overrides

[Crate overrides](/crate2nix/30_building/30_crateoverrides/) and `crateConfig` both change the
arguments of `buildRustCrate`, but:

* Crate overrides apply to the crates whose names you list.
  `crateConfig` applies to all crates; use a function to pick crates.
* The attributes a crate override returns replace the crate's attributes, so
  an override that sets `extraRustcOpts` has to append to
  `attrs.extraRustcOpts` itself. `crateConfig` appends lists.
* Crate overrides are applied by `buildRustCrate`, after `crateConfig`: they
  see, and can still change, the attributes that `crateConfig` set.
* `crateConfig` is an argument of `Cargo.nix`. Crate overrides are configured
  through `defaultCrateOverrides`, either as the `Cargo.nix` argument or via
  `buildRustCrateForPkgs`.

## Limitations

`crateConfig` changes how crates are built, not which: it cannot change
dependencies or features, which crate2nix resolves before calling
`buildRustCrate`. Cargo profiles and `.cargo/config.toml` settings such as
`rustflags` are not read, but you can translate them into `crateConfig`.
