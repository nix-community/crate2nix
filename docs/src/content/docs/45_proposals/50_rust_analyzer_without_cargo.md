---
title: rust-analyzer without cargo
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet: `crate2nix rust-project`, `crate2nix check` and
`rustProject.check = "crate2nix"` don't exist.
[`rustProjectJson`](/crate2nix/30_building/70_rust_analyzer/) does, for
[#268](https://github.com/nix-community/crate2nix/issues/268). These are the
parts of its proposal that come after it.
:::

`rustProjectJson` has two gaps: you have to build it again yourself, and its
checks run cargo, which compiles all dependencies once more. Two commands would
close them, each useful without the other:

1. `crate2nix rust-project` updates the file by itself.
2. `crate2nix check` checks your code against the dependencies that Nix built. It
   is the largest part, and the most work to maintain.

## Updating automatically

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
| none                                 | writes `rust-project.json` next to `Cargo.nix`, with absolute paths                     |
| `-f <file>`                          | the file with the attribute `rustProjectJson`, by default `./Cargo.nix`                 |
| `--flake <installable>`              | build this instead, e.g. `.#rust-project`                                               |
| `--generate [-- <args>]`             | first update `Cargo.lock` as cargo does, and run `crate2nix generate <args>`            |
| `--discover <arg>`                   | write rust-analyzer's messages to stdout instead of a file; report errors in the editor |

The command also leaves a link to the build in `target/crate2nix-check`, which
keeps the garbage collector from deleting what the project refers to. Run the
command again after `cargo clean`, which deletes the link. Before you
use `nix build -o rust-project.json` again, delete the file that it wrote:
`nix build` doesn't replace a regular file.

## Checking without cargo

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
the same rules apply for [when to build it
again](/crate2nix/30_building/70_rust_analyzer/#when-to-build-it-again).

The option `rustProject.check = "crate2nix"` would make it the command that
rust-analyzer runs when you save a file. There would be no *Run* and *Run Test*
buttons, and clippy only by running cargo. You wouldn't need cargo in the shell,
nor what [`devInputs`](/crate2nix/30_building/60_dev_shell/) collects.

## Trade-offs of checking without cargo

* **Toolchain**: it calls the `rustc` of the Nix build by its store path. It has
  to: `rustc` rejects libraries that another version compiled (`E0514`).
* **Cache**: Nix has to compile all dependencies, not only proc-macros and those
  with build scripts, but cargo none. Members checked by it are in
  `target/crate2nix-check` and shared with nothing else.
* **Profile**: the dependencies have the profile of your build, `release` by
  default. But rust-analyzer always turns on `cfg(debug_assertions)`, unless you
  set `"rust-analyzer.cargo.cfgs": []`. So with a `release` build, code behind it
  looks active, but isn't checked.
* **Sandbox**: checks run in your checkout, so `nix build` can still fail after a
  check that passes.

## Design

### What was tried

With a throwaway prototype, nixpkgs' rustc 1.99.1 and rust-analyzer 2026-12-14 on
x86_64-linux:

| Tried                                                                      | Result                                                                                                         |
| :------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------- |
| a script as `discoverConfig`                                               | runs for the first file, and when saving a member's `Cargo.toml`; not for the root `Cargo.toml` or `Cargo.nix` |
| the same with three files open, and with a new file that no crate includes | it runs several times at once, and again for the new file                                                      |
| saving a member that another one uses, with a `flycheck` command           | the command runs only for the saved member                                                                     |
| a script that calls `rustc` against the Nix-built dependencies             | reported after 0.4 s, also as `check.overrideCommand`                                                          |
| `rustc` 1.100.0 checking against a library that Nix built with 1.99.1      | rejected: `E0514`, compiled by an incompatible version of rustc                                                |
| the same `rustc`, but with debug assertions for the checked crate only     | accepted                                                                                                       |
| `cfg(debug_assertions)`, which the file doesn't set                        | on, from rust-analyzer's default for `cargo.cfgs`; off with `[]`, unless the file sets it                      |
| `"."` as the directory of a command                                        | it runs where rust-analyzer was started, not next to the file                                                  |

The discover command was only tried for its protocol: the prototype printed a
file that existed already. So the lock and the link for the garbage collector are
only designed. After a first check of 1.0 s, the prototype of `crate2nix check`
took 0.2 s in a workspace with five members.

Changing a dependency took about 2.5 s: `cargo metadata` and `crate2nix generate`
0.2 s each, and Nix 2 s. The crate had been built before. With cargo,
rust-analyzer needs only the first of the three.

### Absolute paths

`rustProjectJson` has relative paths, as a flake doesn't know the checkout. So
its commands only work if the editor was started in the workspace.
`crate2nix rust-project` knows the checkout. According to its source,
rust-analyzer also runs the discover command again for a crate only if its
`build_file` is an absolute path.

### Alternatives

* **Give cargo the dependencies that Nix built**, by filling its `target`
  directory. Its layout and fingerprints are internal to cargo, and
  `buildRustCrate` calls `rustc` differently, so cargo would compile everything
  again.
* **`nix build` as the check command**, e.g. with the
  [clippy check](/crate2nix/37_testing/10_checks/#clippy). It copies the source
  to the store, evaluates for a second or more on each save, compiles without
  incremental results, and prints store paths in a build log rather than
  rustc's JSON.

### Risks

* rust-analyzer calls the format and the discover protocol "provisional and
  subject to change".
* `crate2nix check` repeats how `buildRustCrate` calls `rustc` (flags, lints,
  link arguments, environment). Differences show up as errors in only one of
  the two. It also needs crate2nix's CLI in the shell, in a version that fits
  the library.
* Users who find a stale `rust-project.json` in their checkout get confusing
  errors, since it silently replaces cargo in rust-analyzer. So it must never
  be created as a side effect, e.g. of entering a dev shell.

## Open questions

* **Are these worth maintaining?** Recommendation: decide when somebody uses
  `rustProjectJson`.
* **Should a check include the members that use the saved one?** Recommendation:
  not by default, as it is slower with each dependent. Without it, errors in
  other members only show up when you save them or build.
* **Should `check = "crate2nix"` have *Run Test* buttons?** They could call the
  member's [`testRunner`](/crate2nix/37_testing/30_test_binaries/#updating-snapshot-tests-insta),
  which runs the tests in the checkout. Recommendation: later, as Nix then
  compiles the member's test build after every edit, without incremental
  results.
* **What if a proc-macro member doesn't compile?** Today, the build of
  `rustProjectJson` fails and the old file stays. It could instead leave out the
  proc-macro with a warning, so that a first build always works.
* **Should `rustProjectJson` exist for a single member**, too, e.g.
  `workspaceMembers.<name>.rustProjectJson`? Recommendation: not at first. It
  would evaluate and build less in a large workspace, but only one
  `rust-project.json` applies to a directory.
* **Should `crate2nix rust-project` generate `Cargo.nix` by default?**
  Recommendation: no, only with `--generate`, as it changes a file that is
  checked in, and some projects generate it with arguments or [while
  building](/crate2nix/20_generating/20_auto_generating/).
