---
title: "Using crate overrides"
---

You can patch the individual crate derivations with `crateOverrides`, for
example to add native library dependencies such as openssl!

NixOS comes with
[`defaultCrateOverrides`](https://github.com/NixOS/nixpkgs/blob/master/pkgs/build-support/rust/default-crate-overrides.nix)
which specifies mostly some additional native `buildInputs` for various popular
crates. If you are using a rust crate with native dependencies which is not yet
covered, you can add additional `buildInputs` with the `crateOverride` parameter
(similar to `features`):

```nix
let
  customBuildRustCrateForPkgs = pkgs: pkgs.buildRustCrate.override {
    defaultCrateOverrides = pkgs.defaultCrateOverrides // {
      funky-things = attrs: {
        buildInputs = [ pkgs.openssl ];
      };
    };
  };
  generatedBuild = callPackage ./crate2nix/Cargo.nix {
    buildRustCrateForPkgs = customBuildRustCrateForPkgs;
  };
in generatedBuild.rootCrate.build
```

You can also use the power of nix to add an input conditionally, e.g. only
when the crate is built for Linux:

```nix
let
  customBuildRustCrateForPkgs = pkgs: pkgs.buildRustCrate.override {
    defaultCrateOverrides = pkgs.defaultCrateOverrides // {
      funky-things = attrs: {
        buildInputs =
          [ pkgs.openssl ]
          ++ pkgs.lib.optionals
            pkgs.stdenv.hostPlatform.isLinux
            [ pkgs.dbus ];
      };
    };
  };
  generatedBuild = callPackage ./crate2nix/Cargo.nix {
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

To change the arguments of all crates, e.g. to pass extra options to `rustc`,
use `allCrates` of
[`crate2nixConfig`](/crate2nix/30_building/36_crate2nix_config/) instead.

`crateOverrides` are not restricted to buildInputs however. You should also be
able to add patches and the like! (I didn't try that, though.)

The source of a git dependency is its whole repository, and `workspace_member`
says in which directory the crate is, e.g. `"lib1"`. An override that replaces
`src` without setting `workspace_member`, e.g. with the crate's own directory
(`lib1 = attrs: { src = "${attrs.src}/lib1"; };`), gets `workspace_member =
null`, so `buildRustCrate` searches the new `src` for the crate; set
`workspace_member` in the override to choose the directory yourself. This
also holds for the crate overrides of a custom `buildRustCrateForPkgs`, e.g.
`pkgs: pkgs.buildRustCrate.override { defaultCrateOverrides = ...; }`.

`crateOverrides` are a feature of the underlying [`buildRustCrate` support in
NixOS](https://nixos.org/manual/nixpkgs/stable/#compiling-rust-crates-using-nix-instead-of-cargo)
that crate2nix uses.
