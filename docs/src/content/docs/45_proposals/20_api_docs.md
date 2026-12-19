---
title: API documentation (rustdoc)
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Approved, not implemented yet. This page documents the API for
[#115](https://github.com/nix-community/crate2nix/issues/115). The open
questions at the end are still open.
:::

`rootCrate` and every entry of `workspaceMembers` have two attributes next to
`build` that build HTML API documentation with `rustdoc`. As with the tests,
you configure them in
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/), not with
`.override`:

| Attribute of a member | Like cargo's          | Output                                                                 |
| :-------------------- | :-------------------- | :--------------------------------------------------------------------- |
| `build`               | `cargo build`         | the library, in `lib`, and `bin/`                                      |
| `doc`                 | `cargo doc --no-deps` | `share/doc/`: the docs of the crate only                               |
| `docWithDependencies` | `cargo doc`           | `share/doc/`: the docs of the crate and of all its normal dependencies |

They are separate from `build`, so `build` doesn't change and broken docs
never block the package. A [check](/crate2nix/37_testing/10_checks/) makes
sure that the docs keep building without warnings:

| Check | Like cargo's                                  | Does                                                 |
| :---- | :-------------------------------------------- | :--------------------------------------------------- |
| `doc` | `RUSTDOCFLAGS=-Dwarnings cargo doc --no-deps` | documents the member and fails on rustdoc's warnings |

The `doc` check is not the [`doctests`](/crate2nix/37_testing/20_tests/#doctests)
check: that one runs the code examples in the docs, this one only generates
the docs.

## Building the docs

```bash
nix build -f Cargo.nix rootCrate.docWithDependencies
xdg-open result/share/doc/my_crate/index.html
```

In a flake, e.g. to publish the docs of a library, with the check enabled in
`crate2nix-config.nix`:

```nix
# crate2nix-config.nix
{ lib, ... }:
{
  baseConfig = "0.16";
  # Broken intra-doc links and other rustdoc warnings fail the check.
  localCrates.checks.doc.enable = lib.mkDefault true;
}
```

```nix
let
  my_lib = cargoNix.workspaceMembers.my_lib;
in
{
  packages.default = my_lib.build;
  packages.docs = my_lib.docWithDependencies;
  checks = cargoNix.checks; # { my_lib-doc = …; … }
}
```

## Configuring the docs

The docs document the crates with the features of `build`, so the features
of the `Cargo.nix`. To document a feature, enable it for the whole build, as
with [examples](/crate2nix/45_proposals/10_examples_and_benches/#building-examples):

```nix
# crate2nix-config.nix
{
  rootFeatures = [ "default" "serde" ];
}
```

Flags for `rustdoc` go into `doc.flags`, for all crates in `allCrates`, for
the workspace in `localCrates`, or for one crate in `crates.<name>`:

```nix
# crate2nix-config.nix
{
  # The members' own docs, with their private items.
  localCrates.doc.flags = [ "--document-private-items" ];
  # Only for `docWithDependencies`: a dependency whose docs don't build is
  # left out, and links to it don't resolve.
  crates.weird_sys.doc.enable = false;
  # Only for the check, not for `doc`.
  crates.my_lib.checks.doc.args = [ "-Dwarnings" "-Wrustdoc::missing_crate_level_docs" ];
}
```

## Options

| Option              | Type            | Default            | Meaning                                                                               |
| :------------------ | :-------------- | :----------------- | :------------------------------------------------------------------------------------ |
| `doc.flags`         | list of strings | `[ ]`              | appended to the `rustdoc` command line of the crate's docs, also in the `doc` check   |
| `doc.enable`        | bool            | `true`             | whether the crate is documented in the `docWithDependencies` of the members using it  |
| `checks.doc.enable` | `null` or bool  | `null` (disabled)  | whether the member has the `doc` check                                                |
| `checks.doc.args`   | list of strings | `[ "-Dwarnings" ]` | arguments for `rustdoc` in the check; definitions replace the default and concatenate |

`doc` is singular like `test` and `example` (and cargo's `[lib] doc = …`).
Unlike `example.build` and `test.build`, `doc.flags` and `doc.enable` apply in
every layer, `dependencyCrates` included: `docWithDependencies` documents the
dependencies, too, so `allCrates.doc.flags` changes their docs and
`localCrates.doc.flags` only those of the workspace. `doc.enable` only leaves
a crate out of the `docWithDependencies` of others; a member's own `doc` and
`docWithDependencies` always document the member. Like the other checks,
`checks.doc` exists for workspace members only; in `dependencyCrates` it has
no effect, with a warning, and enabling it in `crates.<name>` for a crate that
isn't a member is an error, see
[Validation and warnings](/crate2nix/90_reference/40_crate2nix_config_semantics/#validation-and-warnings).

The check is in `workspaceMembers.<member>.checks.doc` and
`cargoNix.checks."<member>-doc"`. The
[flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts) adds
it with `crate2nix.checks.enable = true`.

## Output layout

The output looks like cargo's `target/doc`: one directory per crate, plus
the shared static files, `search-index.js` and the source pages, under
`share/doc`:

```text
result/share/doc/
├── index.html          -> redirect to my_crate/index.html
├── my_crate/
├── serde/              (docWithDependencies only)
├── search-index.js
├── src/
└── static.files/
```

## Semantics

* Only crates with a library target have API docs. For a binary-only crate,
  `doc` documents the binary, like `cargo doc` does. A library with
  `doc = false` in its `[lib]` section is left out of `docWithDependencies`,
  as by cargo, like with `doc.enable = false`.
* `rustdoc` is called with the same edition, features, `--cfg` flags,
  environment (including `env` of crate2nixConfig, so that `env!` expands) and
  `--extern` flags as the library in `build`. Build scripts aren't run again:
  their output is reused, so crates that generate code into `OUT_DIR` can be
  documented. So the docs depend on `build`'s library and dependencies, and
  every setting that changes them (`buildInputs`, `extraRustcOpts`, profiles,
  …) changes the docs, too; there is no `doc.build`.
* Features: the dev-dependencies aren't involved, as with `cargo doc`, so the
  docs use `build`'s feature set, not that of the tests, and share its
  dependency builds.
* `docWithDependencies` documents the crate and its transitive normal
  dependencies (not build or dev dependencies) in a single derivation, in
  dependency order, so that links between the crates work and the search
  index covers all of them. Proc-macro crates are included.
* `[package.metadata.docs.rs]` is ignored.
* Flags: `build.rustdocflags` (and `target.<triple>.rustdocflags`) of
  [`.cargo/config.toml`](/crate2nix/32_configuring/70_cargo_config/) are
  applied with `dotCargoConfig`, as `RUSTDOCFLAGS` by cargo, and come before
  `doc.flags`, so these win. In the check, `checks.doc.args` come last. The
  library's `extraRustcOpts` and rustflags aren't passed to rustdoc, as with
  cargo and the [doctests](/crate2nix/37_testing/20_tests/#doctests).
* `doc.flags` is an option of crate2nixConfig, not an argument of
  `buildRustCrate`: crate overrides can't set it.
* `rustdoc` must come from the same toolchain as `rustc`. It does for nixpkgs'
  `rustc`, rust-overlay and fenix toolchains.
* Cross-compilation: the docs are generated for the host platform (so
  `cfg(target_os = ...)` items match the target), but `rustdoc` runs on the
  build platform. No binaries are executed, so the check always exists.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) has `doc` and `docWithDependencies` too, with
  `doc.flags` and `doc.enable`, but no checks: it accepts `checks.doc` and
  ignores it, with a warning.

## Open questions / alternatives

* Caching: `docWithDependencies` rebuilds the docs of all dependencies when
  any of them changes. rustdoc's unstable `--merge`/`--parts-out-dir` options
  would allow one cached derivation per crate whose outputs are merged
  cheaply, but they need nightly or `RUSTC_BOOTSTRAP`.
* The earlier draft of this proposal configured the docs with
  `doc.override { features = …; extraRustdocOpts = …; }`, and
  `extraRustdocOpts` as a crate attribute in crate overrides. Options in
  crate2nixConfig follow `testBuildOnly`, the checks and
  [examples and benchmarks](/crate2nix/45_proposals/10_examples_and_benches/)
  instead: the settings live in one place and are shared by every import of
  the `Cargo.nix`, flags concatenate instead of replacing each other, and
  nothing re-instantiates the member's dependency graph for other features.
* Other features than `build`'s, e.g. `all-features` as docs.rs often uses:
  a `doc.features` option would resolve and build the dependencies again with
  these features. Until then, import the `Cargo.nix` a second time with
  `crate2nixConfig.rootFeatures`.
* Should `doc` live on the crate derivation (`build.doc`, a passthru
  attribute) instead of next to `build`?
* Should there be an `allWorkspaceMembersDoc` that documents all members in
  one tree, as `cargo doc --workspace` does, like
  `allWorkspaceMembersTestBuildOnly`? That's probably the most common use case
  for publishing docs.
* Should the flake-parts module also add `packages.<member>-doc` with
  `crate2nix.packages.enable`?
* Implementation: `buildRustCrate` in nixpkgs doesn't support rustdoc. Either
  [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/)
  gets an upstreamable patch for it (similar to `buildTests`), or crate2nix
  runs `rustdoc` in its own derivation and takes the build script output from
  the library build. In the first case, with nixpkgs' `buildRustCrate`,
  evaluating `doc`, `docWithDependencies` or the check is an error that
  explains how to switch, as for `doctests`.
