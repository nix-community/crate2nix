---
title: Flakes and flake-parts
description: Packages and checks of a Cargo.nix in a flake, by hand or with the flake-parts module.
---

A `Cargo.nix` works in a flake as in any Nix file. This page shows how to
expose its builds and checks as flake outputs, by hand or with crate2nix's
flake-parts module. [Recommended setup](/crate2nix/10_getting_started/10_recommended_setup/)
has a complete flake.

## Checks in a flake

Checks are separate attributes, never part of the release build:

```nix
{
  outputs = { self, nixpkgs, crate2nix, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      cargoNix = pkgs.callPackage ./Cargo.nix {
        crate2nixConfig = { lib, ... }: {
          # crate2nix's buildRustCrate, for doctests and clippy; not needed
          # with baseConfig "0.16" and a Cargo.nix generated with
          # --no-embed-lib.
          buildRustCrateForPkgs = crate2nix.tools.x86_64-linux.buildRustCrateForPkgs;
          localCrates.checks = {
            tests.enable = lib.mkDefault true;
            doctests.enable = lib.mkDefault true;
            clippy.enable = lib.mkDefault true;
          };
          crates.my_bindings.checks.clippy.enable = false;
        };
      };
    in
    {
      packages.x86_64-linux.default = cargoNix.workspaceMembers.my_server.build;
      # { "my_server-tests" = …; "my_server-doctests" = …; "my_server-clippy" = …; … }
      checks.x86_64-linux = cargoNix.checks;
    };
}
```

* `workspaceMembers.<m>.build` (and `rootCrate.build`) stays the deployable
  artifact: no config makes it run tests.
* `workspaceMembers.<m>.checks.<check>` (and `rootCrate.checks.<check>`) are
  the enabled checks of a member: `tests` (all test targets, in one
  derivation), `doctests`, `clippy` and `clippyTests` (with
  `checks.clippy.tests`). All but `tests` need [crate2nix's
  `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/), as above. See
  [Checks](/crate2nix/37_testing/10_checks/) for what each of them does.
* `cargoNix.checks` is the flat set for flakes: `"<member>-<check>"`.
* `cargoNix.allWorkspaceMembersChecks.checks` are the same derivations as
  `cargoNix.checks`, evaluated together, which is much faster for a
  workspace with many members if all checks are evaluated anyway, e.g. by
  `nix flake check`. With `featureUnification = "workspace"` (as in
  `baseConfig = "0.16"`), `cargoNix.checks` is as fast; see
  [Checking all workspace members](/crate2nix/30_building/10_building_binaries/#checking-all-workspace-members).
* The config decides which checks exist. Without any `checks` setting and
  without a base config, there are none, as in crate2nix 0.15;
  `baseConfig = "0.16"` enables `checks.tests` for the workspace members.

## With flake-parts

crate2nix's flake exports a flake-parts module, `perSystem.crate2nix` (its options are
in the [option reference](/crate2nix/90_reference/30_options/#flake-parts-module)):

```nix
{
  inputs.crate2nix.url = "github:nix-community/crate2nix";

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.crate2nix.flakeModules.default ];
      perSystem = { config, ... }: {
        crate2nix = {
          cargoNix = ./Cargo.nix;
          # A deferred module: definitions from several flake modules merge.
          config = { pkgs, ... }: {
            baseConfig = "0.16";
            crates.openssl-sys.buildInputs = [ pkgs.openssl ];
          };
          # Other arguments of Cargo.nix; they win over `config`.
          args = { };
        };
        packages.default = config.crate2nix.cargoNixResult.rootCrate.build;
      };
    };
}
```

`cargoNixResult` is `Cargo.nix` called with `config` as `crate2nixConfig`
(only if it has definitions, so that no modules are evaluated otherwise),
`args`, and crate2nix's library if the `Cargo.nix` takes one. `cargoNix`
can also be the result of `generatedCargoNix`.

The module can also fill the flake's packages, off by default:

```nix
perSystem = {
  crate2nix.packages.enable = true; # packages.<member>, packages.default
};
```

`packages.<member>` is each workspace member's `build`; `packages.default`
is the root crate's, or `allWorkspaceMembers` without a `rootCrate` (in a
workspace with several members). If the crates are built with [crate2nix's
`buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/), as with
`baseConfig = "0.16"` and a `Cargo.nix` generated with `--no-embed-lib`,
there are also:

| Package               | Is the member's                                                                                   | For members with                                        |
| :-------------------- | :------------------------------------------------------------------------------------------------ | :------------------------------------------------------ |
| `"<member>-examples"` | [`examplesBuild`](/crate2nix/37_testing/40_examples_and_benches/) (like `cargo build --examples`) | examples                                                |
| `"<member>-benches"`  | [`benchesBuild`](/crate2nix/37_testing/40_examples_and_benches/) (like `cargo bench --no-run`)    | benchmarks                                              |
| `"<member>-doc"`      | [`docWithDependencies`](/crate2nix/30_building/50_api_docs/) (like `cargo doc`)                   | a library or binary to document (without `doc = false`) |

and for the whole workspace:

| Package | Is                                                                                                                       | If                                             |
| :------ | :----------------------------------------------------------------------------------------------------------------------- | :--------------------------------------------- |
| `doc`   | [`allWorkspaceMembersDoc`](/crate2nix/30_building/50_api_docs/#documenting-the-workspace) (like `cargo doc --workspace`) | any member has a library or binary to document |

E.g. `nix build .#my_lib-doc` and then open
`result/share/doc/my_lib/index.html`, or `nix build .#doc` and
`result/share/doc/index.html` for the docs of all members in one tree.
`doc` is there with a single member, too, so that `.#doc` works in every
workspace. With nixpkgs' `buildRustCrate`, which can't build them, these
packages are left out, so that the flake's packages still evaluate. A
workspace member with the name of such a package (e.g. a member `foo-doc`
next to `foo`, or a member `doc`) keeps its own package.

`crate2nix.checks.enable = true` fills the flake's `checks` with
`cargoNix.checks`, the [checks](#checks-in-a-flake) that `config` enables
(e.g. the tests with `baseConfig = "0.16"`), also off by default.
Setting [`crate2nix.upToDateCheck.enable`](/crate2nix/90_reference/30_options/#crate2nixuptodatecheckenable)
to `true` adds the check that [`Cargo.nix` is up to
date](/crate2nix/20_generating/10_generating/#checking-that-cargonix-is-up-to-date).

`crate2nix.addToDevshells = [ "default" ]` adds the libraries, tools and environment
variables that the crates need to `devshells.default` of devshell's flake-parts module,
see [Development shell](/crate2nix/30_building/60_dev_shell/#with-devshell).
