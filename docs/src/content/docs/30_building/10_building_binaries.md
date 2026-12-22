---
title: Building binaries
---

## Recommended settings

We recommend [`baseConfig = "0.16"`](/crate2nix/20_generating/10_generating/#recommended-settings) in
`crate2nix-config.nix`. It also adds the tests as
[checks](#checking-all-workspace-members); building doesn't run them.

## Single binary crates

If your `Cargo.nix` was generated for a single binary crate (i.e. workspace)
then the derivation that builds your binary can be accessed via the
`rootCrate.build` attribute. Use this command to build it and make the result
available in the result directory:

```bash
your_crate_name="super_duper"
nix build -f Cargo.nix rootCrate.build
./result/bin/${your_crate_name}
```

Within a nix file (e.g. your manually written `default.nix`), you can access the
derivation like this:

```nix
let cargo_nix = callPackage ./Cargo.nix {};
in cargo_nix.rootCrate.build
```

## Cargo workspaces with multiple crates

If your `Cargo.nix` was generated for a workspace (i.e. not a single binary)
then the derivation that builds your binary CANNOT be accessed via the
`rootCrate` attribute. There is no single root crate.

Instead, you can conveniently access the derivations of all your workspace
members through the `workspaceMembers` attribute. Use this command to build one
of the workspace members and make the result available in the result directory:

```bash
your_crate_name="super_duper"
nix build -f Cargo.nix workspaceMembers.${your_crate_name}.build
./result/bin/${your_crate_name}
```

Within a nix file (e.g. your manually written `default.nix`), you can access the
derivation like this:

```nix
let cargo_nix = callPackage ./Cargo.nix {};
in cargo_nix.workspaceMembers."${your_crate_name}".build
```

### Building all or many workspace members

To build every member of the workspace into one output, use
`allWorkspaceMembers`:

```bash
nix build -f Cargo.nix allWorkspaceMembers
```

To work with the members separately, for example to expose each of them as a
flake package or check, or to pick only some of them, use
`allWorkspaceMembers.members`:

```nix
let cargo_nix = callPackage ./Cargo.nix {};
in cargo_nix.allWorkspaceMembers.members."${your_crate_name}"
```

Each `allWorkspaceMembers.members.<name>` is the same derivation as
`workspaceMembers.<name>.build`. The difference is in evaluation:

* With `featureUnification = "package"`, the
  [default](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig) without
  a base config, each `workspaceMembers.<name>.build` evaluates the dependency graph of
  its member on its own. If you evaluate many members this way, the dependencies they
  share are evaluated again for every member. In a workspace with hundreds of members,
  that can take minutes and gigabytes of memory.
* `allWorkspaceMembers` and `allWorkspaceMembers.members` evaluate all members
  together and share the crates they have in common. That's much cheaper when
  you need many members, but evaluating any single one of them resolves the
  features and dependency graphs of all members (only the requested member's
  derivations are instantiated). An evaluation error in one member's
  dependency graph, such as a missing package, therefore also breaks the
  others.
* With [`featureUnification = "workspace"`](/crate2nix/32_configuring/20_feature_unification/), which
  `baseConfig = "0.16"` sets, all
  members get the same features, so `workspaceMembers.<name>.build` shares
  the crates the members have in common, too, and only instantiates the
  crates of the members you evaluate. `allWorkspaceMembers` then uses the same shared crates.
* `allWorkspaceMembers.members` always uses the `rootFeatures`,
  [`crate2nixConfig`](/crate2nix/30_building/20_crate2nix_config/) and other arguments of
  the `Cargo.nix` call. There is no `.override`; to build one member with other
  features, use `workspaceMembers.<name>.build.override { ... }`.

| You want to                                             | Use                                                                                       |
| :------------------------------------------------------ | :---------------------------------------------------------------------------------------- |
| build one or a few members                              | `workspaceMembers.<name>.build`                                                           |
| build or check all (or most) members                    | `allWorkspaceMembers.members.<name>`                                                      |
| get all members' outputs in one directory               | `allWorkspaceMembers`                                                                     |
| set inputs, flags or checks, or features of all members | [`crate2nix-config.nix`](/crate2nix/30_building/20_crate2nix_config/)                     |
| build one member with its own features                  | `workspaceMembers.<name>.build.override { ... }`                                          |
| run one check of one member                             | `workspaceMembers.<name>.checks.<check>`                                                  |
| run the checks of all (or most) members                 | `allWorkspaceMembersChecks.checks`                                                        |
| build the test executables of all (or most) members     | `allWorkspaceMembersTestBuildOnly.members.<name>`                                         |
| get the inputs of all members for a dev shell           | [`allWorkspaceMembersDevInputs`](/crate2nix/30_building/60_dev_shell/)                    |
| document all members and their dependencies in one tree | [`allWorkspaceMembersDoc`](/crate2nix/30_building/50_api_docs/#documenting-the-workspace) |

### Checking all workspace members

The [checks that crate2nixConfig enables](/crate2nix/30_building/30_flakes/#checks-in-a-flake)
have the same trade-off. With `featureUnification = "package"` (the [default](/crate2nix/30_building/20_crate2nix_config/#base-configs-baseconfig)
without a base config), `cargoNix.checks` evaluates the checks of each member
on its own: the crates of a member's build and those of its tests (with its
dev-dependencies) are instantiated separately, and again for every member.
`allWorkspaceMembersChecks.checks` holds the same derivations by the same
names (`"<member>-<check>"`), but evaluates all members together, and shares
the crates that the members, and the build and the tests of a member, have in
common:

```nix
{
  # In a flake that checks every member anyway, e.g. in CI:
  checks.x86_64-linux = cargoNix.allWorkspaceMembersChecks.checks;
}
```

```bash
# Builds all checks, linked into one directory:
nix build -f Cargo.nix allWorkspaceMembersChecks
```

Evaluating any one of them evaluates the crate graphs of all members, so
`nix build .#checks.x86_64-linux.my_server-tests` is faster with
`cargoNix.checks`, and an evaluation error in one member breaks all of them.
With [`featureUnification = "workspace"`](/crate2nix/32_configuring/20_feature_unification/),
as with `baseConfig = "0.16"`, `cargoNix.checks` already shares the crates and `allWorkspaceMembersChecks`
gains nothing.

`allWorkspaceMembersTestBuildOnly` does the same for the test executables
that [`testBuildOnly`](/crate2nix/37_testing/30_test_binaries/)
builds: `allWorkspaceMembersTestBuildOnly.members.<name>` is the same
derivation as `workspaceMembers.<name>.testBuildOnly`, and
`allWorkspaceMembersTestBuildOnly` links them all by member name. As for the
checks, evaluating one of them evaluates the test graphs of all members (with
`featureUnification = "package"`), so for a single member
`workspaceMembers.<name>.testBuildOnly` is faster:

```bash
nix build -f Cargo.nix allWorkspaceMembersTestBuildOnly
ls result/my_server/tests
```

## Exporting the resolved crate graph

To inspect or analyze the dependency graph with other tools, export it from
the generated `Cargo.nix`:

```bash
nix build -f Cargo.nix crateGraphJson
jq . result
```

For rust-analyzer, there is
[`rustProjectJson`](/crate2nix/30_building/70_rust_analyzer/) instead.

Regenerate `Cargo.nix` with a version of crate2nix supporting the export and,
for non-embedded files, use a library with this API.

The JSON file uses the current `crate2nixConfig`, root features and platform.
By default it includes the normal builds of the root crate and all workspace
members, with their transitive dependencies. Use the `crateGraph` function to
select different roots or include test builds:

```nix
let
  cargoNix = pkgs.callPackage ./Cargo.nix {
    crate2nixConfig.featureUnification = "workspace";
  };
  ids = map (member: member.packageId)
    (builtins.attrValues cargoNix.workspaceMembers);
in
cargoNix.crateGraph {
  roots = { build = ids; test = ids; };
}
```

The result is an attribute set with:

* `schemaVersion`: the export schema version.
* `featureUnification`, `resolverVersion`, `rootFeatures`, `targetFeatures`,
  `extraTargetFlags` and `cargoMetadataFeatureOptions`: the resolution settings.
* `roots.build` and `roots.test`: maps from package IDs to node IDs.
* `packages`: the crate metadata from `Cargo.nix`, by package ID, for the
  packages in the exported graph.
* `nodes`: the resolved crate variants, by node ID. Each contains its package
  ID, resolved features, platform, build role, profile, source (if available),
  merged crate configuration, and enabled dependency edges. Each edge's
  `node` refers to the corresponding node ID. Different features or build
  roles can give the same package multiple nodes, even when Nix would reuse
  the same derivation. Normal and test graphs are also kept separate.

Node IDs are opaque graph-local identifiers, not Nix derivation hashes.
The export covers feature and platform resolution and declarative
`dropDependencies`, not arbitrary custom builders or the effects of
`overrideBuildRustCrateArgs` and legacy crate overrides. Functions are
omitted; paths and derivations are represented as strings. Store paths are
informational: exporting the graph does not build its crate dependencies
or retain the referenced store objects as dependencies of the JSON file.
The file can contain configuration values such as environment variables,
so take care before publishing it.

This is an inspection format, not input for `lib/build-from-json.nix`.
It is evaluated only when requested.
