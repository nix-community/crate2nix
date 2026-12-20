---
title: API documentation (rustdoc)
---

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

For the whole workspace, `allWorkspaceMembersDoc` documents all members and
their dependencies in one tree, like `cargo doc --workspace`, see
[Documenting the workspace](#documenting-the-workspace).

They are separate from `build`, so `build` doesn't change and broken docs
never block the package. A [check](/crate2nix/37_testing/10_checks/) makes
sure that the docs keep building without warnings:

| Check  | Like cargo's                                  | Does                                                 |
| :----- | :-------------------------------------------- | :--------------------------------------------------- |
| `docs` | `RUSTDOCFLAGS=-Dwarnings cargo doc --no-deps` | documents the member and fails on rustdoc's warnings |

The `docs` check is not the [`doctests`](/crate2nix/37_testing/20_tests/#doctests)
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
  # Needs crate2nix's `buildRustCrate`, which the base config "0.16" uses
  # for a Cargo.nix generated with `--no-embed-lib`; otherwise pass
  # `buildRustCrateForPkgs`, as for the doctests.
  # Broken intra-doc links and other rustdoc warnings fail the check.
  localCrates.checks.docs.enable = lib.mkDefault true;
}
```

```nix
let
  my_lib = cargoNix.workspaceMembers.my_lib;
in
{
  packages.default = my_lib.build;
  packages.docs = my_lib.docWithDependencies;
  checks = cargoNix.checks; # { my_lib-docs = …; … }
}
```

With the [flake-parts
module](/crate2nix/30_building/30_flakes/#with-flake-parts),
`crate2nix.packages.enable = true` adds the package `"<member>-doc"`, the
member's `docWithDependencies`, for each workspace member:

```bash
nix build .#my_lib-doc
xdg-open result/share/doc/my_lib/index.html
```

* Only if the crates are built with crate2nix's `buildRustCrate`: with
  nixpkgs' one, there are no `"<member>-doc"` packages, so that the flake's
  packages still evaluate.
* Not for members with nothing to document: a library with `doc = false`
  (or none) and no binary without `doc = false`. The `requiredFeatures` of the
  binaries aren't considered: a member whose only documented binary lacks
  its required features gets a package without docs.
* A workspace member that is itself named `"<member>-doc"` (e.g. `foo-doc`
  next to `foo`) keeps its package; the docs of `foo` are then only in
  `cargoNixResult.workspaceMembers.foo.docWithDependencies`.
* It is `docWithDependencies` rather than `doc`, as `cargo doc` (without
  `--no-deps`) is what one builds to browse the docs: the types of the
  dependencies in signatures are links, and the search covers them. In `doc`,
  they aren't links (unless a dependency sets `html_root_url`). It costs a
  rustdoc run for each dependency; with the default
  `doc.features = "build"`, the dependencies aren't compiled again, as the
  docs reuse their builds. For the docs of the member only, e.g. to publish
  them next to those on docs.rs, use
  `config.crate2nix.cargoNixResult.workspaceMembers.<member>.doc`.

## Documenting the workspace

`allWorkspaceMembersDoc`, next to `allWorkspaceMembersChecks` and
`allWorkspaceMembersTestBuildOnly`, documents all workspace members and their
normal dependencies in one tree, like `cargo doc --workspace`: links between
all of them work, and the search covers all of them.

```bash
nix build -f Cargo.nix allWorkspaceMembersDoc
xdg-open result/share/doc/index.html
```

```nix
{
  packages.docs = cargoNix.allWorkspaceMembersDoc;
}
```

* **Members**: every member is documented as in its `doc`, with its library
  and its binaries, also with `doc.includeInDependents = false`, which only
  leaves a crate out of the docs of other crates. As with `cargo doc
  --workspace`, a member whose library has `doc = false` is documented
  without its library, but with its binaries. Each member gets its
  `doc.rustdocFlags`, its lints and its `capLints`, as in its `doc`.
* **Dependencies**: as in `docWithDependencies`: the transitive normal
  dependencies of all members, each once, with their lints capped; not those
  whose library has `doc = false` or with `doc.includeInDependents = false`.
* **Duplicates**: of the crates with the same library name, a member wins
  over the dependencies, also over a newer version; otherwise the newest
  version wins, as in `docWithDependencies` (and cargo's
  `remove_duplicate_doc`). Of several members with the same library name, the
  newest version, otherwise the first in dependency order. The library of a
  member with `doc = false` isn't documented, so it doesn't hide a
  dependency with its name.
* **Features**: as `cargo doc --workspace`, the features are resolved once
  for all members together, each member with its `doc.features`: with
  `"build"` those of `build` (`rootFeatures`), with `"all"` all of its
  features, with a list these. So the members can have different
  `doc.features`, like `cargo doc --workspace --features
  my_lib/serde,my_cli/color`, and a dependency (or a member) is documented
  with the union of the features that the members enable for it. Every crate
  is documented once, with one set of features: there is nothing to choose
  between.
  * With `featureUnification = "workspace"` (as with `baseConfig = "0.16"`)
    and all members with `"build"`, that's the crate graph of `build`: the
    docs share all crate derivations with `build`.
  * With `featureUnification = "package"`, each member's `build` has a crate
    graph of its own, so the same dependency can have different features in
    the builds of two members. The tree resolves the features of the
    workspace together anyway, as cargo does for `cargo doc --workspace`:
    crates whose features differ from those of a member's `build` are built
    again for the docs, the others are shared. A member's own `doc` and
    `docWithDependencies` keep their own graph, so they can differ from the
    tree, as with cargo, where `cargo doc -p my_lib` resolves only `my_lib`.
  * With `featureUnification = "metadata"`, every crate has the features of
    the generation, and the tree uses the graph of `build`. `doc.features`
    other than `"build"` is an error, as for `doc`.
* **`index.html`**: with a root crate (a package at the root of the
  workspace), a redirect to its docs (those of its library, or of its binary
  with the name of the crate), like the `index.html` of `docWithDependencies`;
  otherwise, or if there are no such docs, a list of the members' docs, of
  their libraries and binaries.
* There is no `docs` check for the tree: the members' `docs` checks cover
  their docs.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode) has
  `allWorkspaceMembersDoc`, too, with the features that cargo resolved for
  the whole workspace.
* With nixpkgs' `buildRustCrate`, it behaves like `doc`: inspecting it (e.g.
  its `name`) works, building or evaluating its derivation is an error that
  explains how to switch.
* The [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts)
  adds it as the package `doc` with `crate2nix.packages.enable = true`
  (`nix build .#doc`), next to the `"<member>-doc"` packages: only with
  crate2nix's `buildRustCrate` and if any member has something to document,
  like these. It is added for a workspace with a single member, too, where
  it documents the same crates as `"<member>-doc"`, so that `.#doc` is the
  docs of the workspace in every flake. A workspace member named `doc` keeps
  its package; the tree is then only in
  `config.crate2nix.cargoNixResult.allWorkspaceMembersDoc`.

## Configuring the docs

By default, the docs document the crates with the features of `build`, as
`cargo doc` does. `doc.features` chooses other features for the docs of a
member, e.g. all of them, as docs.rs often does:

```nix
# crate2nix-config.nix
{
  # Like `cargo doc --all-features`.
  crates.my_lib.doc.features = "all";
  # Like `cargo doc --no-default-features --features serde`: "default" must
  # be listed, as in `rootFeatures`.
  crates.my_other_lib.doc.features = [ "default" "serde" ];
}
```

Flags for `rustdoc` go into `doc.rustdocFlags`, for all crates in
`allCrates`, for the workspace in `localCrates`, or for one crate in
`crates.<name>`:

```nix
# crate2nix-config.nix
{
  # The members' own docs, with their private items.
  localCrates.doc.rustdocFlags = [ "--document-private-items" ];
  # A dependency whose docs don't build: left out of `docWithDependencies`,
  # links to it don't resolve.
  crates.weird_sys.doc.includeInDependents = false;
  # Only for the check, not for `doc`.
  crates.my_lib.checks.docs.args = [ "-Dwarnings" "-Wrustdoc::missing_crate_level_docs" ];
}
```

## Options

| Option                    | Type                                  | Default            | Meaning                                                                                                                       |
| :------------------------ | :------------------------------------ | :----------------- | :---------------------------------------------------------------------------------------------------------------------------- |
| `doc.rustdocFlags`        | list of strings                       | `[ ]`              | appended to the `rustdoc` command line of the crate's docs, also in the `docs` check                                          |
| `doc.includeInDependents` | bool                                  | `true`             | whether the crate is documented in the `docWithDependencies` of the members that depend on it and in `allWorkspaceMembersDoc` |
| `doc.features`            | `"build"`, `"all"` or list of strings | `"build"`          | the features of the documented member: those of `build`, all of them, or these (with `"default"` for the default features)    |
| `checks.docs.enable`      | `null` or bool                        | `null` (disabled)  | whether the member has the `docs` check                                                                                       |
| `checks.docs.args`        | list of strings                       | `[ "-Dwarnings" ]` | arguments for `rustdoc` in the check; definitions replace the default and concatenate                                         |

`doc` is a block of a layer, singular like `test` (and cargo's `[lib] doc = …`),
the check plural like `tests`. They combine like the other settings of a
layer: the `doc.rustdocFlags` of all layers that apply to a crate are
concatenated, and two different values of `doc.includeInDependents` or of
`doc.features` are a conflict that a priority (`lib.mkDefault`,
`lib.mkForce`) resolves. `doc`
isn't allowed in `test.build`, `buildPlatform` or `targetPlatform` (an
error): a crate is documented once, also a proc-macro that is built for the
build platform.

Unlike `test.build`, `doc.rustdocFlags` and `doc.includeInDependents`
apply in every layer, `dependencyCrates` included: `docWithDependencies`
documents the dependencies, too, so `allCrates.doc.rustdocFlags` changes
their docs and `localCrates.doc.rustdocFlags` only those of the workspace.
`doc.features` chooses the features of a documented member, so it has no
effect in `dependencyCrates`, with a warning.
`doc.includeInDependents` only leaves a crate out of the `docWithDependencies`
of others; a member's own `doc` and `docWithDependencies` always document the
member. Like the other checks, `checks.docs` exists for workspace members
only; in `dependencyCrates` it has no effect, with a warning, and enabling it
in `crates.<name>` for a crate that isn't a member is an error, see
[Validation and warnings](/crate2nix/90_reference/40_crate2nix_config_semantics/#validation-and-warnings).

`doc.rustdocFlags` is not `test.run.doc."*".flags`: those are the arguments of
the doctests (`rustdoc --test-args`), these are flags for generating the docs.

The check is in `workspaceMembers.<member>.checks.docs`,
`rootCrate.checks.docs` if there is a root crate,
`cargoNix.checks."<member>-docs"` and
`cargoNix.allWorkspaceMembersChecks.checks."<member>-docs"`. The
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

* As with `cargo doc`, the library and the binaries of a member are
  documented; a binary with the same name as the library is skipped. Of the
  dependencies, only the libraries are documented. A target with
  `doc = false` in `Cargo.toml` isn't documented, as by cargo, so a library
  with `doc = false` is left out of `docWithDependencies`, like with
  `doc.includeInDependents = false`.
* `rustdoc` is called with the same edition, features, `--cfg` flags of the
  build script and `--extern` flags as the library in `build`. Build scripts
  aren't run again: their output is reused, so crates that generate code into
  `OUT_DIR` can be documented. So the docs depend on `build`'s library and
  dependencies, and settings that change these (`buildInputs`, profiles, …)
  rebuild the docs, too; there is no `doc.build`.
* Environment: rustdoc gets the variables that cargo sets for the library
  (`CARGO_*`, `OUT_DIR`, those of `cargo:rustc-env` of the build script), the
  `env` of crate2nixConfig and the `[env]` of `.cargo/config.toml`, so that
  `env!` expands as when compiling the library. Variables that only crate
  overrides set aren't passed on: set them in `env` of crate2nixConfig. The
  [doctests](/crate2nix/37_testing/20_tests/#doctests) don't get
  `env`, as they run in the test check, where `test.run.doc."*".env` sets it.
* Features: the dev-dependencies aren't involved, as with `cargo doc`. With
  `doc.features = "build"` (the default), the docs use `build`'s feature
  set, not that of the tests, and share its dependency builds. With
  `"all"` (all features of the member, as `cargo doc --all-features`; those
  that the `Cargo.nix` records, which a `Cargo.nix` of crate2nix 0.16 or
  newer does for local crates, also those that enable nothing) or a
  list of features (as `cargo doc --no-default-features --features ...`;
  `"default"` must be listed, as in `rootFeatures`), the member's graph is
  resolved a second time with these features, the same machinery that gives
  the tests their own feature set: the member and the dependencies whose
  features change are built again for the docs, the others are shared with
  `build`. `docWithDependencies` documents the dependencies with the features
  that this resolution gives them (`allWorkspaceMembersDoc` resolves the
  features of all members together, see [Documenting the
  workspace](#documenting-the-workspace)). With
  `featureUnification = "workspace"`, the other workspace members take part
  in the resolution with `rootFeatures`, as for `build`; with `"metadata"`, every crate has the
  features of the generation, so `doc.features` other than `"build"` is an
  error, as is `rootFeatures` there. The `docs` check uses `doc.features`,
  too.
* `doc.features` is about the documented member: it applies in
  `localCrates`, `allCrates` and `crates.<member>`. In `dependencyCrates`,
  or in a `crates.<name>` that matches no workspace member, it has no
  effect, with a warning, like the checks.
* `docWithDependencies` documents the crate and its transitive normal
  dependencies (not build or dev dependencies) in a single derivation, in
  dependency order, so that links between the crates work and the search
  index covers all of them. Proc-macro crates are included.
* Lints: as cargo does, the docs of dependencies are generated with
  `--cap-lints allow`, so that their warnings, or `-Dwarnings` in
  `allCrates.doc.rustdocFlags`, don't break `docWithDependencies`. The
  members' docs honour their `capLints`. The `docs` check never caps lints,
  like `clippy`, so `capLints = "warn"` (as in the base config `"0.16"`)
  doesn't turn its `-Dwarnings` into warnings.
* `[lints]` of `Cargo.toml`: with `lints = "cargo"` (as for `localCrates` in
  the base config `"0.16"`), rustdoc gets the `rust` and `rustdoc` tables, as
  with `cargo doc`, e.g. `rustdoc::broken_intra_doc_links = "deny"`. The
  `lints` option then applies to rustdoc, too. As in `build`, the lints of
  a crate with lints aren't capped by default; `capLints` caps them.
* `[package.metadata.docs.rs]` is ignored (its `features` and
  `all-features` could become the default of `doc.features` later).
* Flags: `build.rustdocflags` (and `target.<triple>.rustdocflags`) of
  [`.cargo/config.toml`](/crate2nix/32_configuring/70_cargo_config/) are
  applied with `dotCargoConfig`, as `RUSTDOCFLAGS` by cargo, and come before
  `doc.rustdocFlags`, so these win; the doctests get them too, as with cargo.
  `target.'cfg(...)'.rustdocflags` has no effect, as with cargo, with a
  warning. In the check,
  `checks.docs.args` come last. The library's `extraRustcOpts` and rustflags
  aren't passed to rustdoc, as with cargo: a `--cfg` that the docs need goes
  into `doc.rustdocFlags`, too.
* `doc.rustdocFlags` is set in crate2nixConfig. There is no crate attribute
  for it in crate overrides (`overrideBuildRustCrateArgs` can still reach the
  arguments of `buildRustCrate`, as for everything else).
* `rustdoc` must come from the same toolchain as `rustc`. It does for nixpkgs'
  `rustc`, rust-overlay and fenix toolchains.
* Cross-compilation: the docs are generated for the host platform (so
  `cfg(target_os = ...)` items match the target), but `rustdoc` runs on the
  build platform. No binaries are executed, so the check always exists.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) has `doc`, `docWithDependencies` and
  `allWorkspaceMembersDoc` too, with
  the `doc` options, but no checks: it accepts `checks.docs` and ignores it,
  with a warning. cargo resolved the features of the JSON, so the docs have
  those of `build`: `doc.features` is ignored, with a warning.
* The docs need [crate2nix's
  `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/) (its
  `rustdocOf` argument, see [the design
  notes](/crate2nix/70_design/30_build_rust_crate/)). With nixpkgs'
  `buildRustCrate`, evaluating `doc`, `docWithDependencies`,
  `allWorkspaceMembersDoc` or the check is
  an error that explains how to switch, as for the `doctests`.

## Decisions

* Implementation: `buildRustCrate` in nixpkgs doesn't support rustdoc.
  [crate2nix's `buildRustCrate`](/crate2nix/30_building/90_build_rust_crate/)
  got an upstreamable patch for it (`rustdocOf`, similar to `buildTests`):
  the derivation of a crate built with `rustdocOf = <its build>` doesn't
  compile it, but installs a `run-rustdoc` program that documents the crate
  with the build script output and the dependencies of that build. crate2nix
  runs these programs in one derivation for each tree of docs.
* The earlier draft of this proposal configured the docs with
  `doc.override { features = …; extraRustdocOpts = …; }`, and
  `extraRustdocOpts` as a crate attribute in crate overrides
  (`extraRustdocOpts` is now `doc.rustdocFlags`). Options in crate2nixConfig
  follow `testBuildOnly` and the checks instead: the settings live in one
  place and are shared by every import of the `Cargo.nix`, and flags
  concatenate instead of replacing each other.
* Features: `doc.features` chooses them in crate2nixConfig, for a member,
  and resolves the features once more only where the docs need it, with the
  machinery of the tests' feature resolution, instead of importing the
  `Cargo.nix` again with other `rootFeatures`. `"all"` needs all features
  of the member, so the `Cargo.nix` records the features of local crates
  that don't enable anything, too. `[package.metadata.docs.rs]` could become
  its default later.

* `allWorkspaceMembersDoc`: the features of all members are resolved
  together, each member with its own `doc.features`, as
  `cargo doc --workspace --features member/feature` does. The alternatives
  were to require the same `doc.features` for all members (an error
  otherwise), or an option for the features of the tree. Both make the
  common case, one library with `doc.features = "all"` among members with
  the default, need extra configuration, and resolving together never
  conflicts: features are additive. With `featureUnification = "package"`,
  the tree resolves the workspace together, too, instead of combining the
  members' own graphs, where the same dependency can have several feature
  sets and only one can be documented: picking one would leave links from
  other members dangling, an error would make the tree unusable for most
  workspaces with this setting.

* The flake-parts module's package for `allWorkspaceMembersDoc` is `doc`:
  short, like `nix build .#doc` for `cargo doc --workspace`, and it can't
  clash with the generated packages (`default`, `"<member>-examples"`,
  `"<member>-benches"`, `"<member>-doc"`), only with a member named `doc`,
  which keeps its package, as for the other generated packages. It is added
  for a single member, too, although it then duplicates `"<member>-doc"`:
  that keeps the rule simple (any member with docs) and `.#doc` the same in
  every workspace. The cost: `nix flake check` evaluates it, and CI that
  builds all packages builds the docs twice.

## Open questions / possible later additions

* Caching: `docWithDependencies` rebuilds the docs of all dependencies when
  any of them changes. rustdoc's unstable `--merge`/`--parts-out-dir` options
  would allow one cached derivation per crate whose outputs are merged
  cheaply, but they need nightly or `RUSTC_BOOTSTRAP`.
* Should `doc` live on the crate derivation (`build.doc`, a passthru
  attribute) instead of next to `build`?
