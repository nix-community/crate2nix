---
title: rust-analyzer with the dependencies of Nix
---

rust-analyzer normally asks cargo about your project, and cargo then compiles
your dependencies again for its build scripts, proc-macros and checks, although
Nix has built them already. `rustProjectJson` describes the project to
rust-analyzer in its
[`rust-project.json`](https://rust-analyzer.github.io/book/non_cargo_based_projects.html)
format instead, with the crate graph of your `Cargo.nix`, and the sources, build
script results and proc-macros of your Nix build.

**Most projects don't need this.** cargo and rust-analyzer in a development
shell are simpler, and see a changed `Cargo.toml` immediately:

| Your situation                                                                          | Use                                                                         |
| :-------------------------------------------------------------------------------------- | :-------------------------------------------------------------------------- |
| cargo works in your shell                                                               | cargo                                                                       |
| cargo only lacks native libraries, tools or variables                                   | cargo with [`devInputs`](/crate2nix/30_building/60_dev_shell/)              |
| the Nix build patches, configures or generates dependencies in a way that cargo doesn't | `rustProjectJson`                                                           |
| build scripts and proc-macros take long, and are in your Nix cache                      | `rustProjectJson`, maybe with [`check = null`](#checking-and-running-tests) |

It doesn't replace cargo completely: by default, cargo still checks your code
when you save a file, and compiles the dependencies for that once more. See
[Trade-offs](#trade-offs).

## Quick start

Build the file into the root of your workspace:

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

Generate `Cargo.nix` again first if it is from crate2nix 0.16 or older.

## When to build it again

The file describes the project at the time you built it. Editing Rust code
needs no update, but these changes do. Editors that watch files for rust-analyzer
load the new file by themselves. Otherwise, run *rust-analyzer: Reload workspace*.

| Change                                             | Do                                                          |
| :------------------------------------------------- | :---------------------------------------------------------- |
| dependencies, features or targets in `Cargo.toml`  | `crate2nix generate --no-locked`, then build the file again |
| `crate2nixConfig`, the toolchain or nixpkgs        | build the file again                                        |
| the `build.rs` of a member, or files that it reads | build the file again                                        |
| the code of a proc-macro member                    | build the file again to see the new expansion               |

`--no-locked` also updates `Cargo.lock`. You don't need it if cargo has done that
already, e.g. when it checked a file that you saved. An old file shows no error:
rust-analyzer just doesn't find the names of a new dependency.

If the build fails, e.g. since a proc-macro member doesn't compile, the old
`rust-project.json` stays in place. Other members may be broken: they aren't
compiled for it, except where a build script (also through `links`) or a
proc-macro of the workspace needs them.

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
| `null`              | nothing                                | no buttons                |

`<crate>` has the form `my_server@0.1.0`, so that it is unique in the workspace.

These commands use the `cargo` and `rustc` of the Nix build, by their store
paths, whatever is in the `PATH` of your editor. Everything else that cargo needs
must be there: a C compiler, the native dependencies and the environment
variables of your crates, e.g. from
[`devInputs`](/crate2nix/30_building/60_dev_shell/). Start the editor from that
shell. cargo also needs the network or its cache, to download the dependencies
once more.

Start the editor in the workspace root or below it, as rust-analyzer runs the
commands in the directory in which it was started. Above it, they fail with
``could not find `Cargo.toml` ``.

Saving a file checks only its own crate, not the members that use it, unlike
rust-analyzer with cargo. In one measurement, in a generated workspace with 80
members, this took 1 second for a crate that many others use, and `cargo check
--workspace` 19 to 29 seconds. To
check more, or with clippy, set `rust-analyzer.check.overrideCommand` in your
editor, which wins over this option:

```json
{
  "rust-analyzer.check.overrideCommand": [
    "cargo", "clippy", "--workspace", "--all-targets", "--message-format=json"
  ]
}
```

That command uses the toolchain in your `PATH`. The setting
`rust-analyzer.check.command`, e.g. `"clippy"`, has no effect.

*Run* is only there for members with exactly one binary, since rust-analyzer
can't tell the command which one to run. Examples and benchmarks don't have it.
*Run Test* is there for single tests, but not for whole modules or doctests.

## Options

Both are settings of the whole build in
[`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/). They change no
derivation except `rustProjectJson`, and crate2nix leaves `rust-project.json` out
of the source of your crates, so updating it rebuilds nothing.

| Option                   | Type              | Default   | Meaning                                                                                                               |
| :----------------------- | :---------------- | :-------- | :-------------------------------------------------------------------------------------------------------------------- |
| `rustProject.check`      | `"cargo"`, `null` | `"cargo"` | the commands for checking, running and testing, [see above](#checking-and-running-tests)                              |
| `rustProject.sysrootSrc` | `null` or path    | `null`    | the source of the standard library; `null` takes the toolchain's `rust-src` or, for nixpkgs' `rustc`, that of nixpkgs |

A toolchain without `rust-src` that isn't nixpkgs' needs `sysrootSrc`: without
it, rust-analyzer doesn't know `std`, and the build prints a warning (`nix build`
shows it with `-L`). For a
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

Paths in the checkout, also `CARGO_MANIFEST_DIR` of a member, are relative to
`rust-project.json`, as a flake doesn't know where your checkout is.

## Trade-offs

|                                   | cargo in a dev shell | `rustProjectJson`                                                        |
| :-------------------------------- | :------------------- | :----------------------------------------------------------------------- |
| Who compiles dependencies         | cargo                | both: Nix those with build scripts and proc-macros, cargo all for checks |
| Same `rustc` as your Nix build    | if your shell has it | yes                                                                      |
| Same settings as your Nix build   | no                   | in rust-analyzer, but not in checks                                      |
| Changed dependencies or toolchain | seen by itself       | old state until you update                                               |
| Checks after saving               | the whole workspace  | one crate                                                                |
| *Run* and *Run Test* buttons      | yes                  | *Run*: members with one binary; *Run Test*: single tests                 |
| clippy on save                    | with `check.command` | with `check.overrideCommand`                                             |
| Disk                              | `target/`            | both `target/` and the Nix store                                         |

### Is it the same toolchain?

* **What Nix compiles**: yes. The dependencies, proc-macros and build scripts, and
  the server that runs the proc-macros, come from the toolchain of your
  `Cargo.nix`. So does the source of the standard library, unless you set
  `sysrootSrc`.
* **Checks, *Run* and *Run Test***: yes, `rustc`, `rustdoc` and `cargo`. If your
  shell has the same toolchain, as in the [recommended
  setup](/crate2nix/10_getting_started/10_recommended_setup/), they share the
  files in `target/` with the cargo in your terminal. Otherwise, cargo compiles and
  stores everything once for each of the two, but not again when you switch.
* **Your own `overrideCommand`**: that is up to your shell.
* **rust-analyzer itself** can come from anywhere, but must be recent enough for
  the toolchain's proc-macro server. Take both from the same nixpkgs or the same
  toolchain where you can.

### Is the cache shared?

Partly. Dependencies are shared where the editor and your builds need exactly the
same ones. The checks and `nix build` never share your own crates.

| Compiled code                   | Where                   | Shared with                                                                            |
| :------------------------------ | :---------------------- | :------------------------------------------------------------------------------------- |
| dependencies that Nix built     | Nix store, binary cache | other checkouts, CI, your team and, where they are the same, `nix build`               |
| dependencies that cargo checked | `target/`               | `cargo check`; `cargo build` and `cargo test` only reuse proc-macros and build scripts |
| members, built by Nix           | Nix store, binary cache | `nix build` and CI, but not the checks                                                 |

With `featureUnification = "package"`, the default without a base config, Nix
builds a dependency once more for the editor if your members enable different
features of it. With `"workspace"`, as in `baseConfig = "0.16"`, it doesn't.

Where only tests need a crate or a feature, the editor uses the dependencies of
your test builds. With `baseConfig = "0.16"`, tests have a profile of their own,
so they share no dependencies with the other builds.

So build `rustProjectJson` in CI, too, if a fresh checkout should find everything
in your binary cache. cargo compiles all dependencies on top of that, unless you
set `check = null`. And `nix build` compiles a member that you changed, and those
that use it, even if the editor has just checked them.

### What does it cost?

* **Building the file again** without changes takes about as long as evaluating the
  build of a member, 1 second in a small workspace. After a change in a member with
  a build script, it runs that script again.
* **Compiling**: proc-macros, dependencies with a build script and the build scripts
  of members, each with their own dependencies. For crate2nix itself, that is about
  a third of its 87 external crates.
* **Disk**: the sources of the dependencies and the results of their build scripts,
  about 50 MB for crate2nix. The link also keeps the toolchain, almost 2 GB, which
  your builds need anyway.

### Is it the same build?

The editor sees the features, `cfg`s, environment variables and patches of the
Nix build, with these differences:

* **cargo knows nothing of your `Cargo.nix`.** The checks compile the dependencies
  without the patches and settings of `crate2nixConfig`. If only Nix can build
  your dependencies, set `check = null`.
* **Features** are united over the workspace, see [What's in it](#whats-in-it).
  `cargo check -p <crate>` only enables those that this crate needs. So a check
  can report errors that neither rust-analyzer nor a build with
  `featureUnification = "workspace"` has.
* **Profile**: dependencies that Nix built have the profile of your build,
  `release` by default. But rust-analyzer always turns on `cfg(debug_assertions)`,
  as `cargo check` does, unless you set `"rust-analyzer.cargo.cfgs": []`.
* **Sandbox**: checks run in your checkout, with files, network and variables that
  a Nix build doesn't have. `nix build` can still fail after a check that passes,
  e.g. if a file isn't added to git.

## Limitations

* rust-analyzer finds `rust-project.json` only in the directory that you open
  and those above it. If you open another one, name the file in the setting
  `rust-analyzer.linkedProjects`. If that is above the workspace root, the check
  on save, *Run* and *Run Test* don't work. For the checks, set
  `check.overrideCommand` as [above](#checking-and-running-tests): rust-analyzer
  runs that one in the workspace root.
* The file must be in the workspace root, also if your `Cargo.nix` isn't (e.g.
  `nix/Cargo.nix`) or is [generated while
  building](/crate2nix/20_generating/20_auto_generating/): its paths are relative to
  that.
* `include!` and `include_str!` with `env!("CARGO_MANIFEST_DIR")` in a member show
  an error in the editor, since that path is relative. Paths relative to the source
  file work, and so do proc-macros that read files.
* rust-analyzer's settings for the features and arguments of cargo, e.g.
  `cargo.features`, have no effect. Choose features with
  [`rootFeatures`](/crate2nix/90_reference/30_options/#rootfeatures). The
  exception is `cargo.cfgs`, which [adds to those of the
  file](#is-it-the-same-build).
* If the dev-dependencies of a member depend on the member itself, that
  dev-dependency isn't resolved in the unit tests of its library.
  rust-analyzer has the same gap with cargo.
* Files that hooks or patches of crate2nixConfig create in the source of a
  member don't exist in your checkout, so rust-analyzer doesn't see them. Of
  dependencies, it sees what patches change, but not what hooks such as
  `preConfigure` do.
* New files need no update, except for new targets, e.g. in `src/bin/` or
  `tests/`: these are recorded by `crate2nix generate`.
* `CARGO_BIN_EXE_<name>`, which integration tests read, is only a placeholder in
  rust-analyzer. `cargo test` sets it properly.
* Cross-compilation: `pkgsCross.<target>.callPackage ./Cargo.nix { }` gives a
  project with the `cfg`s of the target, and proc-macros for your machine. It has
  no *Run* and *Run Test*, which run on your machine.
* [JSON mode](/crate2nix/90_reference/50_compatibility/#json-mode)
  (`lib/build-from-json.nix`) doesn't have `rustProjectJson`, and warns about
  the options in `rustProject`.

This was tested on Linux and with the toolchain of nixpkgs, but not yet with
toolchains of rust-overlay or fenix, on macOS, or in particular editors. rust-analyzer
calls the format of the file provisional, so a new version can need a new crate2nix.
Please [report](https://github.com/nix-community/crate2nix/issues) what doesn't work.

A command that updates the file by itself, and checks without cargo, are
[proposals](/crate2nix/45_proposals/50_rust_analyzer_without_cargo/).
