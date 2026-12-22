---
title: rust-analyzer without cargo
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet, and under review: none of the attributes, options and
commands on this page exist. It proposes an API for
[#268](https://github.com/nix-community/crate2nix/issues/268). The first part,
up to [Limitations](#limitations), documents the feature as if it existed. The
[design](#design) part has the experiments behind it, the alternatives and the
[open questions](#open-questions).
:::

rust-analyzer normally asks cargo about your project, and cargo then compiles
your dependencies again for its build scripts, proc-macros and checks, although
Nix has built them already. `rustProjectJson` describes the project to
rust-analyzer in its
[`rust-project.json`](https://rust-analyzer.github.io/book/non_cargo_based_projects.html)
format instead, with the crate graph of your `Cargo.nix` and the dependencies
that Nix built.

**Most projects don't need this.** cargo and rust-analyzer in a development
shell are simpler, and see a changed `Cargo.toml` immediately:

| Your situation                                                                          | Use                                                                     |
| :-------------------------------------------------------------------------------------- | :---------------------------------------------------------------------- |
| cargo works in your shell                                                               | cargo                                                                   |
| cargo only lacks native libraries, tools or variables                                   | cargo with [development inputs](/crate2nix/45_proposals/30_dev_shell/)  |
| the dependencies take long to compile, and are in your Nix cache                        | `rustProjectJson`                                                       |
| the Nix build patches, configures or generates dependencies in a way that cargo doesn't | `rustProjectJson`                                                       |
| you don't want to use cargo in the shell at all                                         | `rustProjectJson` with [`check = "crate2nix"`](#checking-without-cargo) |

## Quick start

Build the file into the directory of your `Cargo.nix`, the workspace root:

```bash
nix build -f Cargo.nix rustProjectJson -o rust-project.json
echo /rust-project.json >> .gitignore
```

Then restart rust-analyzer. It prefers a `rust-project.json` to a `Cargo.toml`,
so you don't need any settings in the editor, if you open the workspace root or
a directory below it. To go back to cargo, delete the file and restart
rust-analyzer.

`rust-project.json` is a link into the Nix store. It keeps the garbage
collector from deleting the dependencies that rust-analyzer reads. Don't commit
it: it only works on your machine.

In a flake, make it a package, so that it uses the same nixpkgs, toolchain and
settings as your builds:

```nix
packages.rust-project = cargoNix.rustProjectJson;
```

```bash
nix build .#rust-project -o rust-project.json
```

With the [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts),
`cargoNix` is `config.crate2nix.cargoNixResult`.

## When to build it again

The file describes the project at the time you built it. Editing Rust code
needs no update, but these changes do. The editor usually loads the new file by
itself. If not, run *rust-analyzer: Reload workspace*.

| Change                                             | Do                                              |
| :------------------------------------------------- | :---------------------------------------------- |
| dependencies, features or targets in `Cargo.toml`  | `crate2nix generate`, then build the file again |
| `crate2nixConfig`, the toolchain or nixpkgs        | build the file again                            |
| the `build.rs` of a member, or files that it reads | build the file again                            |
| the code of a proc-macro member                    | build the file again to see the new expansion   |

If the build fails, e.g. since a proc-macro member doesn't compile, the old
`rust-project.json` stays in place. Other members may be broken: they aren't
compiled for it, except where a build script (also through `links`) or a
proc-macro of the workspace needs them.

### Updating automatically

rust-analyzer can run a command that describes the project, instead of reading
a file. `crate2nix rust-project --discover` is such a command. E.g. for VS Code,
in `.vscode/settings.json`:

```json
{
  "rust-analyzer.workspace.discoverConfig": {
    "command": ["crate2nix", "rust-project", "--generate", "--discover", "{arg}"],
    "progressLabel": "crate2nix",
    "filesToWatch": ["Cargo.toml"]
  }
}
```

Delete `rust-project.json` if you use this. rust-analyzer runs the command when
you open Rust files that it doesn't know yet, and when you save the `Cargo.toml`
of a crate, but not when you save the `Cargo.toml` of a workspace without a root
crate, `Cargo.nix` or your Nix files. For these, restart rust-analyzer.

rust-analyzer may start the command several times at once. Only one of them
works at a time, and the others use its result. `--generate` only applies when
you saved a `Cargo.toml`, so that opening a file never changes `Cargo.lock` or
`Cargo.nix`.

| Argument of `crate2nix rust-project` | Meaning                                                                                 |
| :----------------------------------- | :-------------------------------------------------------------------------------------- |
| none                                 | writes `rust-project.json` next to `Cargo.nix`, with [absolute paths](#whats-in-it)     |
| `-f <file>`                          | the file with the attribute `rustProjectJson`, by default `./Cargo.nix`                 |
| `--flake <installable>`              | build this instead, e.g. `.#rust-project`                                               |
| `--generate [-- <args>]`             | first update `Cargo.lock` as cargo does, and run `crate2nix generate <args>`            |
| `--discover <arg>`                   | write rust-analyzer's messages to stdout instead of a file; report errors in the editor |

The command also leaves a link to the build in `target/crate2nix-check`, which
keeps the garbage collector from deleting what the project refers to. Run the
command again after `cargo clean`, which deletes the link. Before you
use `nix build -o rust-project.json` again, delete the file that it wrote:
`nix build` doesn't replace a regular file.

## Checking and running tests

rust-analyzer finds many errors itself, but not e.g. those of the borrow
checker. It gets these from a command that it runs when you save a file. For a
`rust-project.json`, it runs none by default, so the file contains one, along
with those behind the *Run* and *Run Test* buttons. `rustProject.check` chooses
them:

```nix
# crate2nix-config.nix
{
  rustProject.check = "cargo";
}
```

| `rustProject.check` | When you save a file                   | *Run*, *Run Test*         |
| :------------------ | :------------------------------------- | :------------------------ |
| `"cargo"` (default) | `cargo check -p <crate> --all-targets` | `cargo run`, `cargo test` |
| `"crate2nix"`       | `crate2nix check <crate>`              | no buttons                |
| `null`              | nothing                                | no buttons                |

`<crate>` has the form `my_server@0.1.0`, so that it is unique in the workspace.

`"cargo"` needs what cargo needs: a shell with the native dependencies, and
time to compile the dependencies once more, at the first check. The file runs
`cargo check` with `--message-format=json`, which rust-analyzer needs to read
the errors. The setting `rust-analyzer.check.overrideCommand` of your editor
wins over this option, but `rust-analyzer.check.command`, e.g. `"clippy"`, has no
effect.

Saving a file checks only its own crate, not the members that use it, unlike
rust-analyzer with cargo. Members with several binaries have no *Run* button,
since rust-analyzer can't tell the command which one to run. Neither have
examples and benchmarks.

### Checking without cargo

`crate2nix check` compiles only the members of your workspace, in your
checkout and outside of the Nix sandbox, against the dependencies that Nix
built:

```bash
crate2nix check my_server                         # errors for people
crate2nix check my_server --message-format=json   # as rust-analyzer runs it
```

It checks all targets of the member (library, binaries, tests, examples and
benchmarks) and the libraries of the members it depends on, but not build
scripts: Nix reports their errors when you build the file again. With
`--dependents`, it also checks the members that use it. Proc-macro members
that they use are those that Nix built. Like `cargo check`, it calls `rustc`
with `--emit=metadata` and incrementally, so it doesn't generate code. Its files
are in `target/crate2nix-check`, so it never waits for a running cargo.

It reads the project from `rust-project.json` or, with `--discover`, from the
copy that the last run left in `target/crate2nix-check`. It doesn't run Nix, so
the same rules apply for [when to build it again](#when-to-build-it-again).

## Options

Both are settings of the whole build in
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/). They change no
derivation except `rustProjectJson`, and crate2nix leaves `rust-project.json` out
of the source of your crates, so updating it rebuilds nothing.

| Option                   | Type                             | Default   | Meaning                                                                                                               |
| :----------------------- | :------------------------------- | :-------- | :-------------------------------------------------------------------------------------------------------------------- |
| `rustProject.check`      | `"cargo"`, `"crate2nix"`, `null` | `"cargo"` | the commands for checking, running and testing, [see above](#checking-and-running-tests)                              |
| `rustProject.sysrootSrc` | `null` or path                   | `null`    | the source of the standard library; `null` takes the toolchain's `rust-src` or, for nixpkgs' `rustc`, that of nixpkgs |

A toolchain without `rust-src` that isn't nixpkgs' needs `sysrootSrc`: without
it, rust-analyzer doesn't know `std`, and the build prints a warning. For a
[`toolchain`](/crate2nix/35_toolchains/10_choosing_a_toolchain/), add the
component `rust-src`.

## What's in it

* **Members**: the library, binaries, integration tests, examples, benchmarks
  and build script of every workspace member, and the libraries of other local
  crates. Their sources are those in your checkout, so rust-analyzer sees your
  edits, and "go to definition" opens files that you can edit.
* **Dependencies**: the crates that the members need to build and to test on
  this platform, with their renames, editions and `cfg`s. Their sources are in
  the Nix store, unpacked and patched as for the build.
* **Features**: those of your `Cargo.nix`, with `rootFeatures`. Every crate
  appears once, with all the features that any member or its tests enable, as
  with `cargo check --workspace --all-targets`. That doesn't depend on
  [`featureUnification`](/crate2nix/32_configuring/20_feature_unification/). With
  `"workspace"`, as in `baseConfig = "0.16"`, your builds have the same features,
  except for those that only tests enable. With `"package"` or `"metadata"`, code
  can look fine in the editor and fail in the build of a member that doesn't
  enable the feature.
* **Build scripts**: the `cfg`s, environment variables and `OUT_DIR` that they
  produced in the Nix build, so generated code resolves. For a member, only its
  build script is compiled with what that needs, not the member.
* **Proc-macros**: compiled by Nix, those of the workspace too. rust-analyzer
  runs them with the proc-macro server of the same toolchain.
* **Environment**: `CARGO_PKG_*`, `CARGO_MANIFEST_DIR` and the
  [`env`](/crate2nix/90_reference/30_options/#env) of the crate, for `env!`.
* **Toolchain**: that of the build.

Paths in the checkout are relative to `rust-project.json`, as a flake doesn't
know where your checkout is. For two things, that isn't enough in the file that
`nix build` makes:

* `CARGO_MANIFEST_DIR` of a member is a relative path, too, so macros that read
  files with it may fail in the editor.
* The commands for [checking and running](#checking-and-running-tests) run in
  the directory in which your editor started rust-analyzer. That must be the
  workspace root, or a directory in it for `cargo`.

`crate2nix rust-project` knows the checkout and writes absolute paths, which
avoids both.

## Trade-offs

|                                   | cargo in a dev shell | `rustProjectJson`, `check = "cargo"`                                     | `rustProjectJson`, `check = "crate2nix"` |
| :-------------------------------- | :------------------- | :----------------------------------------------------------------------- | :--------------------------------------- |
| Who compiles dependencies         | cargo                | both: Nix those with build scripts and proc-macros, cargo all for checks | Nix                                      |
| Same `rustc` as your Nix build    | if your shell has it | checks: if your shell has it; the rest: yes                              | yes                                      |
| Same settings as your Nix build   | no                   | in rust-analyzer, but not in checks                                      | yes, except for the sandbox              |
| Changed dependencies or toolchain | seen by itself       | old state until you update                                               | old state until you update               |
| Checks after saving               | the whole workspace  | one crate                                                                | one crate                                |
| *Run* and *Run Test* buttons      | yes                  | yes, except for members with several binaries                            | no                                       |
| clippy on save                    | with `check.command` | with `check.overrideCommand`                                             | only by running cargo                    |
| Disk                              | `target/`            | both `target/` and the Nix store                                         | Nix store, and little in `target/`       |

### Is it the same toolchain?

* **What Nix compiles**: yes. The dependencies, proc-macros and build scripts, and
  the server that runs the proc-macros, come from the toolchain of your
  `Cargo.nix`. So does the source of the standard library, unless you set
  `sysrootSrc`.
* **`check = "crate2nix"`**: yes. It calls that toolchain's `rustc` by its store
  path, whatever is in `PATH`. It has to: `rustc` rejects libraries that another
  version compiled (`E0514`).
* **`check = "cargo"`**, *Run* and *Run Test*: not guaranteed. They use the
  `cargo` and `rustc` in the `PATH` of your editor, like in your terminal. With
  another version there, the editor can report errors and lints that the Nix build
  doesn't have, or miss some. Put the same toolchain into your shell, as the
  [recommended setup](/crate2nix/10_getting_started/10_recommended_setup/) does,
  and start the editor from it. `crate2nix rust-project` warns if the versions
  differ. `nix build` can't.
* **rust-analyzer itself** can come from anywhere, but must be recent enough for
  the toolchain's proc-macro server. Take both from the same nixpkgs or the same
  toolchain where you can.

### Is the cache shared?

Partly. Dependencies are shared where the editor and your builds need exactly the
same ones. Your own crates never are.

| Compiled code                         | Where                    | Shared with                                                                            |
| :------------------------------------ | :----------------------- | :------------------------------------------------------------------------------------- |
| dependencies that Nix built           | Nix store, binary cache  | other checkouts, CI, your team and, where they are the same, `nix build`               |
| dependencies that cargo checked       | `target/`                | `cargo check`; `cargo build` and `cargo test` only reuse proc-macros and build scripts |
| members, checked by `crate2nix check` | `target/crate2nix-check` | nothing else                                                                           |
| members, built by Nix                 | Nix store, binary cache  | `nix build` and CI, but not the checks                                                 |

Nix builds some dependencies once more for the editor, since their features or
their profile differ from those of your builds:

* with `featureUnification = "package"`, the default without a base config,
* where only tests enable a feature,
* if tests have a profile of their own, as with `baseConfig = "0.16"`: your builds
  and your tests then share no dependencies with each other either.

So build `rustProjectJson` in CI, too, if a fresh checkout should find everything
in your binary cache. With `check = "cargo"`, cargo compiles all dependencies on
top of that. And `nix build` compiles a member that you changed, and those that
use it, even if the editor has just checked them.

### Is it the same build?

The editor sees the features, `cfg`s, environment variables and patches of the
Nix build, with these differences:

* **Features** are united over the workspace, see [What's in it](#whats-in-it).
  `cargo check -p <crate>` only enables those that this crate needs. So with
  `check = "cargo"`, it can report errors that neither rust-analyzer nor a build
  with `featureUnification = "workspace"` has.
* **Profile**: dependencies that Nix built have the profile of your build,
  `release` by default. But rust-analyzer always turns on `cfg(debug_assertions)`,
  as `cargo check` does, unless you set `"rust-analyzer.cargo.cfgs": []`. So with
  `check = "crate2nix"` and a `release` build, code behind it looks active, but
  isn't checked.
* **Sandbox**: checks run in your checkout, with files, network and variables that
  a Nix build doesn't have. `nix build` can still fail after a check that passes,
  e.g. if a file isn't added to git.

## Limitations

* rust-analyzer finds `rust-project.json` only in the directory that you open
  and those above it. If you open another one, or your `Cargo.nix` isn't in the
  workspace root (e.g. `nix/Cargo.nix`), put the file into the workspace root all
  the same and name it in the setting `rust-analyzer.linkedProjects` where needed.
  Its paths are relative to the workspace root.
* With a `Cargo.nix` that is [generated while
  building](/crate2nix/20_generating/20_auto_generating/), run `nix build` in the
  workspace root yourself: Nix then only knows a copy of your checkout, so the
  file uses each crate's path in the workspace.
* rust-analyzer's settings for the features and arguments of cargo, e.g.
  `cargo.features`, have no effect. Choose features with
  [`rootFeatures`](/crate2nix/90_reference/30_options/#rootfeatures). The
  exception is `cargo.cfgs`, which [adds to those of the
  file](#is-it-the-same-build).
* If the dev-dependencies of a member depend on the member itself, that
  dev-dependency isn't resolved in the unit tests of its library.
  rust-analyzer has the same gap with cargo.
* Files that hooks or patches of crate2nixConfig create in the source of a
  member don't exist in your checkout, so rust-analyzer doesn't see them.
* New files need no update, except for new targets, e.g. in `src/bin/` or
  `tests/`: these are recorded by `crate2nix generate`.
* Cross-compilation: `pkgsCross.<target>.callPackage ./Cargo.nix { }` gives a
  project with the `cfg`s of the target, and proc-macros for your machine. `run`
  and `testOne` run on your machine, so they are left out.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) doesn't have `rustProjectJson`, and warns about
  the options in `rustProject`.

## Design

### What was tried

A throwaway prototype of about 150 lines of Nix and Python made the file from
`crateGraph` and the derivations of the crates. It ran on x86_64-linux with
nixpkgs' rustc 1.99.1 and rust-analyzer 2026-12-14, and nixpkgs'
`buildRustCrate`, on two projects:

* a workspace with five members: a feature that only one member enables, a
  renamed dependency, a member with a build script (generated code, a `cfg` and
  a variable), a proc-macro member, dev-dependencies, an integration test, and
  two members that need each other through a dev-dependency,
* crate2nix itself, with 88 packages.

| Tried                                                                             | Result                                                                                                                         |
| :-------------------------------------------------------------------------------- | :----------------------------------------------------------------------------------------------------------------------------- |
| `rust-analyzer unresolved-references` on crate2nix                                | no unresolved names                                                                                                            |
| the same on the workspace                                                         | only those of the dev-dependency cycle, the same two as with cargo                                                             |
| "go to definition" over LSP, without cargo and rustc in `PATH`                    | works into dependencies, members and the code in `OUT_DIR`                                                                     |
| each member with the features of its own tests (`featureUnification = "package"`) | wrong: names behind the feature that the other member enables are unresolved, so features must be united                       |
| uniting only the features of the members, with `"package"`                        | wrong: an optional dependency of a member was missing, and two builds of one dependency gave false type errors (`E0308`)       |
| the same with `"workspace"`                                                       | neither error                                                                                                                  |
| relative paths, and `rust-project.json` as a link into the store                  | works, relative to the link                                                                                                    |
| replacing the file while rust-analyzer runs                                       | loaded after the editor's notification about the file; not noticed by rust-analyzer's own watcher (`files.watcher = "server"`) |
| a script as `discoverConfig`                                                      | runs for the first file, and when saving a member's `Cargo.toml`; not for the root `Cargo.toml` or `Cargo.nix`                 |
| the same with three files open, and with a new file that no crate includes        | it runs several times at once, and again for the new file                                                                      |
| saving a member that another one uses, with a `flycheck` command                  | the command runs only for the saved member                                                                                     |
| no `flycheck` command in the file                                                 | a borrow error isn't reported                                                                                                  |
| `cargo check -p <crate>` as `flycheck` command                                    | reported after 8 s the first time, as cargo compiles the dependencies                                                          |
| a script that calls `rustc` against the Nix-built dependencies                    | reported after 0.4 s, also as `check.overrideCommand`                                                                          |
| `rustc` 1.100.0 checking against a library that Nix built with 1.99.1             | rejected: `E0514`, compiled by an incompatible version of rustc                                                                |
| the same `rustc`, but with debug assertions for the checked crate only            | accepted                                                                                                                       |
| `cfg(debug_assertions)`, which the file doesn't set                               | on, from rust-analyzer's default for `cargo.cfgs`; off with `[]`, unless the file sets it                                      |
| `cargo check -p a` for a name behind a feature that only member `b` enables       | `E0425`, while `cargo check --workspace` passes                                                                                |
| two stable versions of `rustc` in turn with the same `target/`                    | cargo compiles everything once for each, and nothing when switching back                                                       |
| dependencies of `build` and `testBuildOnly` with `baseConfig = "0.16"`            | none of the 14 and 18 derivations are the same, because of the profile of the tests; without a base config, all 15 are         |
| `"."` as the directory of a command                                               | it runs where rust-analyzer was started, not next to the file                                                                  |
| `run` and `testOne` commands                                                      | rust-analyzer offers them with the right crate and test name                                                                   |
| a member with a build script, or a binary, that doesn't compile                   | the file still builds, if only the build scripts of members are compiled                                                       |
| a proc-macro member that doesn't compile                                          | building the file fails                                                                                                        |
| a member with a build script and a normal dependency on a broken member           | building the file fails, if the derivation of the build script keeps the normal dependencies                                   |
| `rust-project.json` next to `Cargo.nix`, without a flake                          | today, the link becomes part of the root crate's source: each update changes the crate's derivation                            |

`rust-analyzer diagnostics` isn't enough to test this: it reported nothing for
the project with the missing features. An implementation should test with
`unresolved-references`.

**Not tried**, so assumptions:

* a real editor (only a small LSP client), macOS and cross-compilation,
* git dependencies, alternative registries, patched crates and crates with
  `links`,
* toolchains from rust-overlay or fenix,
* build scripts as crates of the project, and `CARGO_MANIFEST_DIR` in
  proc-macros,
* workspaces with hundreds of members,
* resolving the whole graph for `rustProjectJson` as with `"workspace"` when the
  builds use another `featureUnification`,
* the warning about another toolchain in the shell,
* a derivation for a member's build script without its normal dependencies,
* build script results of dependencies from their `lib` output: the prototype
  ran the build scripts again,
* the discover command beyond its protocol: the prototype printed a file that
  existed already. So the lock and the link for the garbage collector are only
  designed.

### What crateGraph lacks

`crateGraph` has the edges with renames, the features, editions and targets,
and the checkout paths. `rustProjectJson` needs more:

| Needed                               | From                                                                                            |
| :----------------------------------- | :---------------------------------------------------------------------------------------------- |
| sources of dependencies              | a new derivation per crate that unpacks and patches `src`, like nixpkgs' `srcOnly`              |
| build script results of dependencies | `lib/<crate>.out` and `lib/<crate>.opt` in the `lib` output, as for the docs                    |
| build script results of members      | a new derivation: `configurePhase` of the crate, which runs the script, and nothing after it    |
| proc-macros                          | the `.so` in the `lib` output                                                                   |
| `cfg`s for features                  | the features, without entries such as `dep:serde` and `serde/std`, which crate2nix also records |

Four details matter:

* **The graph is resolved as with `featureUnification = "workspace"`**, with the
  dev-dependencies of all members, whatever the builds use. Features, optional
  dependencies and the choice of crates then fit together. Uniting only the
  features afterwards isn't enough, as the experiments show.
* **The build script of a member gets no normal dependencies**, only its build
  dependencies. Otherwise one broken member blocks every member with a build
  script that uses it. The exception are dependencies with `links`, whose
  `DEP_<LINKS>_*` variables the script may read.
* **`.opt` files contain paths of the build sandbox**, e.g. in `OUT_DIR`. They
  have to be rewritten to the `lib` output, as `buildRustCrate` does for the docs.
* **`sourceFilter` must ignore `rust-project.json`**, as it does for `result`
  links. Otherwise every update rebuilds the root crate, and with a build script
  in the root crate, the file could change with every build. This only changes
  the hash of sources that contain such a file.

`crateGraph` promises not to instantiate any builds, and `crateGraphJson` to
be an inspection format. So `rustProjectJson` is an attribute of its own that
uses the same resolved graph, but joins every node with its derivation inside
of crate2nix. The prototype had to guess that join from names, versions and
features.

The `.opt` files are only known after the build, so a small program in the
derivation writes the JSON, not Nix evaluation. That avoids import from
derivation.

### Costs

* **Evaluation**: that of the test builds of all members, since the
  dev-dependencies count. For the five-member workspace, building the file again
  without changes took 1.4 s, for crate2nix instantiating it took 1.6 s,
  compared with 0.9 s for the `build` of its root crate.
* **Changing a dependency** in the workspace took about 2.5 s:
  `cargo metadata` and `crate2nix generate` 0.2 s each, and Nix 2 s. The crate
  had been built before; with a new one, its download and build come on top.
  With cargo, rust-analyzer needs only the first of the three.
* **Builds**: proc-macros, dependencies with a build script (since only a complete
  build has its results in the `lib` output) and the build scripts of members,
  each with their own dependencies. For crate2nix, that is about a third of its
  87 external crates. [Not all of them](#is-the-cache-shared) are the same
  derivations as for your builds. `check = "crate2nix"` needs all dependencies
  compiled.
* **Disk**: the unpacked sources, 51 MB with the build script results for
  crate2nix, as cargo has in `~/.cargo/registry`. The link also keeps the
  toolchain alive, 1.7 GB with LLVM, which your builds need anyway.
* **Checking**: for the workspace, 1.0 s at first and 0.2 s after that for the
  prototype.

### Alternatives

* **Only cargo in a dev shell.** This is what the docs recommend, and what
  `devInputs` for [#111](https://github.com/nix-community/crate2nix/issues/111)
  improves. It stays the recommendation. The two don't depend on each other,
  but with `check = "cargo"`, the shell needs what `devInputs` collects. With
  `check = "crate2nix"`, it doesn't, as cargo compiles nothing.
* **Give cargo the dependencies that Nix built**, by filling its `target`
  directory. Its layout and fingerprints are internal to cargo, and
  `buildRustCrate` calls `rustc` differently, so cargo would compile everything
  again.
* **Generate the file with the crate2nix CLI**, from `cargo metadata`. It
  doesn't know `crate2nixConfig`, the platform's features or the store paths, so
  it would repeat what the Nix code does.
* **Convert `crateGraphJson` with a separate tool.** That was the prototype. It
  can't find the derivations reliably, and every user would maintain it.
* **Absolute checkout paths from Nix evaluation.** `crateGraph` has them with
  `nix build -f`, but in a flake they are store paths: rust-analyzer would show
  read-only copies, without your edits. Hence relative paths. According to its
  source, rust-analyzer only runs the discover command again for a crate whose
  `build_file` is an absolute path, so `crate2nix rust-project` makes them
  absolute.
* **`nix build` as the check command**, e.g. with the
  [clippy check](/crate2nix/37_testing/10_checks/#clippy). It copies the source
  to the store, evaluates for a second or more on each save, compiles without
  incremental results, and prints store paths in a build log rather than
  rustc's JSON.
* **Two entries for a member with a dev-dependency cycle**, with and without
  dev-dependencies. In the prototype, `unresolved-references` still reported
  the same names.

### Risks

* rust-analyzer calls the format and the discover protocol "provisional and
  subject to change". nixpkgs updates rust-analyzer often, so a test in
  crate2nix should run it.
* `crate2nix check` repeats how `buildRustCrate` calls `rustc` (flags, lints,
  link arguments, environment). Differences show up as errors in only one of
  the two. It also needs crate2nix's CLI in the shell, in a version that fits
  the library.
* Users who find a stale `rust-project.json` in their checkout get confusing
  errors, since it silently replaces cargo in rust-analyzer. So it must never
  be created as a side effect, e.g. of entering a dev shell.

### Stages

Each is useful without the next:

1. `rustProjectJson` with `check = "cargo"` or `null`, and the change of
   `sourceFilter`. It adds no command, so it has the gaps of [relative
   paths](#whats-in-it). This is the smallest part that solves the first half of
   [#268](https://github.com/nix-community/crate2nix/issues/268).
2. `crate2nix rust-project`, for absolute paths and automatic updates.
3. `crate2nix check`, the second half of the issue. It is the largest part and
   the most work to maintain.

## Open questions

* **Is this worth maintaining?** Recommendation: yes for stage 1, which is
  small and reuses the crate graph. Decide on stages 2 and 3 when somebody uses
  stage 1.
* **Which check command is the default?** Recommendation: `"cargo"`, as without
  one, rust-analyzer silently reports fewer errors than before. But it compiles
  the dependencies that this feature is meant to save. `null` would be more
  honest for a shell without cargo.
* **Should `check = "cargo"` use the toolchain of the Nix build?** The file could
  set `RUSTC` to its store path, so that checks never use another version. If the
  shell has the same version, that costs nothing. Otherwise, cargo compiles and
  stores everything once more for the editor, and the shell's `cargo` may not fit
  that `rustc`. Recommendation: yes, if a test with rust-overlay and fenix works.
* **Which profile do dependencies get that only tests need**, with a `test`
  profile of its own? Recommendation: that of the tests, so that they are the
  derivations of `testBuildOnly`, and that of the build for all others.
* **Should the default check be `cargo check --workspace`?** It has the same
  features as the editor and finds errors in dependents, but takes longer in large
  workspaces. Recommendation: measure it in stage 1.
* **Should a check include the members that use the saved one?** Recommendation:
  not by default, as it is slower with each dependent. Without it, errors in
  other members only show up when you save them or build.
* **Should `check = "crate2nix"` have *Run Test* buttons?** They could call the
  member's [`testRunner`](/crate2nix/37_testing/30_test_binaries/#updating-snapshot-tests-insta),
  which runs the tests in the checkout. Recommendation: later, as Nix then
  compiles the member's test build after every edit, without incremental
  results.
* **What if a proc-macro member doesn't compile?** Recommendation: the build
  fails and the old file stays. It could instead leave out the proc-macro with a
  warning, so that a first build always works.
* **Should `rustProjectJson` exist for a single member**, too, e.g.
  `workspaceMembers.<name>.rustProjectJson`? Recommendation: not at first. It
  would evaluate and build less in a large workspace, but only one
  `rust-project.json` applies to a directory.
* **Should `crate2nix rust-project` generate `Cargo.nix` by default?**
  Recommendation: no, only with `--generate`, as it changes a file that is
  checked in, and some projects generate it with arguments or [while
  building](/crate2nix/20_generating/20_auto_generating/).
* **Names**: `rustProjectJson` follows `crateGraphJson` and the name of the
  file. Is `rustProject` clear enough for the options, or is `rustAnalyzer`
  better, although other editors' tools could read the file?
