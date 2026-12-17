---
title: Filtering local sources
---

The sources of local crates (workspace members and `path` dependencies) are
copied into the Nix store. By default, crate2nix removes files that never
matter for a build and would only cause rebuilds:

* version control files: `.git`, `.gitignore`
* build output: `target`, `result` symlinks, ...
* editor and IDE files: `.idea`, `.vscode`, `*.iml`, backup files (`*~`,
  `*.bak`, `*.tmp`) and swap files
* the generated `Cargo.nix` and `tests.nix`
* the directories of other local crates inside the crate's directory, see
  [nested crates](#nested-crates)

Every other file of the crate's directory ends up in the source, so editing a
`README.md` or a CI configuration next to `Cargo.toml` rebuilds the crate.
crate2nix doesn't look at `.gitignore`, and it ignores `include`/`exclude` in
`Cargo.toml`, because they only apply to `cargo package`.

## Nested crates

If the directory of a local crate contains other local crates, e.g. a root
package with workspace members in `crates/`, or `polkadot/` with all of
`polkadot/**`, these directories are not part of its source: they are built
from their own sources anyway. Without this, the outer crate's source would
contain all of them, so editing any nested crate would rebuild the outer crate
and everything that depends on it, and the store would get another copy of
all nested crates. `cargo package` also leaves out subdirectories with a
`Cargo.toml`, so a crate that is published to a registry builds without them.

crate2nix only leaves out the directories of crates in the generated
`Cargo.nix` (or `Cargo.json`), i.e. workspace members and path dependencies,
which it knows when generating it: `crate2nix generate` writes them as
`nestedCrates` next to the crate's `relativePath`, e.g.
`nestedCrates = [ "/crates/foo" ];` (in the JSON relative to the crate's
`path` without the leading `/`, e.g. `"crates/foo"`). Other subdirectories
with a `Cargo.toml`, e.g. test fixtures or a template that a build script
reads, stay part of the source, unlike with `cargo package`. So do crates
reached through a symbolic link inside the crate's directory: only
directories are left out, and the link stays. Sources of crates without
nested crates are the same as before. An existing `Cargo.nix` keeps its
sources until it is regenerated.

A crate that reads the files of a nested crate needs them back. Reading a
specific file, e.g. with `include_str!`, `#[path]` or `read_to_string` in a
build script, usually fails to build with a bare `No such file or directory`
from rustc or the build script. Code that enumerates or probes directories
silently behaves differently instead: a build script that counts
`plugins/*/Cargo.toml`, `include_dir!` or rust-embed over a directory that
contains a crate, `Path::exists` checks, or tests that iterate over the
member directories (and pass with none).

Give one crate its whole directory again with the setting
[`crates.<name>.skipNestedCrates`](/crate2nix/90_reference/30_options/#crateskeyskipnestedcrates) of
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/), e.g. in
`crate2nix-config.nix`:

```nix
{
  crates.my-crate.skipNestedCrates = false;
}
```

This gives that crate exactly its source from before (with the default
filter, `localCratesFileset` or `build-from-json.nix`), while all other crates
leave their nested crates out. Turn it off for all crates with the
`skipNestedCrates` option of the whole build:

```nix
{
  skipNestedCrates = false;
}
```

which gives the derivations from before. A crate's own setting wins over it,
so `skipNestedCrates = false` with `crates.my-crate.skipNestedCrates = true`
only leaves out the nested crates of `my-crate`.

With `localCratesFileset`, the attribute set describing the crate contains
`nestedCrates` if they are left out, which `defaultLocalCratesFileset`
uses. With `skipNestedCrates = false` (for the crate or the whole build) it is
absent, so `defaultLocalCratesFileset` keeps them. A `localCratesFileset`
function that doesn't use `defaultLocalCratesFileset` and ignores
`nestedCrates` keeps the nested crates, as before.

`build-from-json.nix` leaves out the same directories, from `nestedCrates` in
the JSON, and takes the same options. Crates from git repositories are out of
scope: their source is the whole checkout.

## Choosing the files: `localCratesFileset`

The [`localCratesFileset`](/crate2nix/90_reference/30_options/#localcratesfileset) option of
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/#settings-of-the-whole-build)
is a function that returns the files of a local crate as a
[`lib.fileset`](https://nixos.org/manual/nixpkgs/stable/#sec-functions-library-fileset).
It is called with an attribute set describing the crate:

| Attribute      | Description                                                                                                                                            |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `src`          | The crate's directory, from `localCratesSrc`                                                                                                           |
| `relativePath` | The directory relative to `Cargo.nix`, e.g. `"/crates/foo"`                                                                                            |
| `crateName`    | The name of the crate                                                                                                                                  |
| `version`      | The version of the crate                                                                                                                               |
| `packageId`    | The crate's package ID in `Cargo.nix`                                                                                                                  |
| `features`     | The features that the crate is built with                                                                                                              |
| `nestedCrates` | The directories of the [nested crates](#nested-crates) relative to `src`, e.g. `[ "/crates/foo" ]`; absent if none, or with `skipNestedCrates = false` |

Further attributes may be added in later versions, so match the argument with
`...`.

The default is available as `defaultLocalCratesFileset` on the result of
`Cargo.nix` and in [`tools.nix`](/crate2nix/20_generating/20_auto_generating/)
(`crate2nix.tools.${system}.defaultLocalCratesFileset` in the flake). It takes
the same attribute set. To remove all Markdown files from the sources:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    crate2nixConfig.localCratesFileset = { src, ... }@crate:
      pkgs.lib.fileset.difference
        (cargoNix.defaultLocalCratesFileset crate)
        (pkgs.lib.fileset.fileFilter (file: file.hasExt "md") src);
  };
in
cargoNix.rootCrate.build
```

Only the files tracked by git (if `./.` is the root of a git checkout,
which isn't the case in a pure flake evaluation), besides the default
exclusions:

```nix
let
  tracked = pkgs.lib.fileset.gitTracked ./.;
  cargoNix = pkgs.callPackage ./Cargo.nix {
    crate2nixConfig.localCratesFileset = crate:
      pkgs.lib.fileset.intersection tracked
        (cargoNix.defaultLocalCratesFileset crate);
  };
in
cargoNix.rootCrate.build
```

Different files for different crates:

```nix
pkgs.callPackage ./Cargo.nix {
  crate2nixConfig.localCratesFileset = { src, crateName, ... }@crate:
    if crateName == "my-server"
    then pkgs.lib.fileset.unions [ (src + "/Cargo.toml") (src + "/src") ]
    else crate2nix.tools.${system}.defaultLocalCratesFileset crate;
}
```

With `crate2nix.tools.${system}.defaultLocalCratesFileset`, the function can
also live in `crate2nix-config.nix`, for every import of `Cargo.nix`.

### Semantics

* `localCratesFileset` applies to the source of every local crate, i.e. every
  crate whose source is a local directory. Crates from crates.io, git or
  other registries are fetched as is.
* The fileset must only contain files in `src`: the crate's source is
  `lib.fileset.toSource { root = src; fileset = ...; }`.
  `src` must be a path to a directory, so `localCratesFileset` doesn't work
  with a `localCratesSrc` that returns a store path (e.g. a derivation or a
  string), nor for [out-of-tree sources](/crate2nix/40_external_sources/20_generating_for_fetched_sources/),
  whose directories are symlinks.
* Without `localCratesFileset`, crate2nix doesn't use `lib.fileset` at all but
  the equivalent `lib.cleanSourceWith` filter, which also works for sources in
  the store and keeps empty directories.
* A `src` set by a [`crateOverrides`](/crate2nix/32_configuring/30_native_dependencies/)
  entry or by the `src` setting of
  [`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/) wins over
  `localCratesFileset`.

## Choosing the source directory: `localCratesSrc`

`Cargo.nix` refers to local crates relative to its own location (`./.`).
With the [`localCratesSrc`](/crate2nix/90_reference/30_options/#localcratessrc)
option of `crate2nixConfig`, you can choose the
directory that contains them instead, e.g. a fetched or patched copy of the
repository:

```nix
pkgs.callPackage ./Cargo.nix {
  crate2nixConfig.localCratesSrc = path: patchedSrc + path;
}
```

`localCratesSrc` is a function from the crate's directory relative to the
directory of `Cargo.nix` (usually the workspace root) to its source. The
relative path starts with a `/`, e.g. `"/crates/foo"`, and is `""` for a crate
in the same directory as `Cargo.nix`. The default is `path: ./. + path`.

crate2nix applies `localCratesFileset`, or the default filter, to the result
of `localCratesSrc`.

This is also what makes the
[faster `generatedCargoNix`](/crate2nix/20_generating/20_auto_generating/#faster-ifd-manifestsonly)
possible: the generated `Cargo.nix` can live in a different store path than
the sources.

If `localCratesSrc` returns a derivation, e.g. a patched copy of the
repository, the default filter needs it at evaluation time, i.e. it is
[import from derivation](https://nix.dev/manual/nix/stable/language/import-from-derivation).

Crates outside of the directory of `Cargo.nix` get a path starting with
`/..`, e.g. `"/../shared"`. That works with the default and other Nix paths,
but not with a source in the Nix store, which doesn't contain its parent
directory.

In the rare case that crate2nix can only refer to a crate with an absolute
path, it uses that path as is: it doesn't call `localCratesSrc`, and
`relativePath` is `null`.

## Recipe: crates that read files outside of their directory

Build scripts often read files from a sibling directory, e.g.
`../proto/service.proto` for code generation
([#346](https://github.com/nix-community/crate2nix/issues/346)). Since only the
crate's own directory ends up in its source, the build fails.

Give the crate a source that contains both directories, and point
`buildRustCrate` at the crate inside it with `workspace_member`:

```nix
# crate2nix-config.nix
{ pkgs, lib, ... }:
{
  crates.my-grpc-service = {
    src = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [
        ./my-grpc-service
        ./proto
      ];
    };
    overrideBuildRustCrateArgs = _: { workspace_member = "my-grpc-service"; };
    nativeBuildInputs = [ pkgs.protobuf ];
  };
}
```

`src` replaces crate2nix's source, also its default filter: all files in
`my-grpc-service` are part of it. With
[`manifestsOnly`](/crate2nix/20_generating/20_auto_generating/#faster-ifd-manifestsonly),
pass these settings as the `crate2nixConfig` argument instead. In a module that you pass as the `crate2nixConfig`
argument, you can use the filter with
`(cargoNix.defaultLocalCratesFileset { src = ./my-grpc-service; })` instead of
`./my-grpc-service`, where `cargoNix` is the result of that call.
