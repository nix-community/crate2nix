/*
  The attributes of a generated Cargo.nix, from its arguments and its data:
  `cargoNix` of crate2nix's library (lib.nix), which a generated Cargo.nix
  calls. A Cargo.nix that embeds the library includes this file and the
  others of the library instead.

  The libraries it builds on: `crate2nixConfigLib` (config.nix),
  `dotCargoConfigLib` (cargo-config.nix) and `cargoNixInternal`
  (default.nix), each still to be called.
*/
{
  crate2nixConfigLib,
  dotCargoConfigLib,
  cargoNixInternal,
  # crate2nix's `buildRustCrateForPkgs`, for the base configs. Null if the
  # library is embedded: a Cargo.nix doesn't contain it.
  crate2nixBuildRustCrateForPkgs ? null,
}:
{
  # The arguments of Cargo.nix that were passed (`@cargoNixArgs`).
  cargoNixArgs,
  # The arguments of Cargo.nix, with their defaults.
  args,
  # The default of the `localCratesSrc` option: the local crates are next to
  # Cargo.nix.
  localCratesSrc,
  # Cargo's feature resolver version, read from Cargo.toml (`resolver`, else
  # implied by the edition).
  resolverVersion,
  # The package id of the root crate, if any.
  rootPackageId ? null,
  # The workspace members, by name: their package ids.
  workspaceMembers ? { },
  # The hashes of the `config.json` of the alternative registries, by URL.
  registries ? null,
  # The data of the crates (`internal.crates`), by package id.
  crates,
  # The cargo profiles of the workspace with the settings of the
  # `[profile.*]` sections of the root Cargo.toml, `inherits` resolved.
  profilesFromCargoToml,
  # The directories whose `.cargo/config.toml` is read with `dotCargoConfig
  # = true`, innermost first.
  dotCargoConfigDirs,
  # The feature options `cargo metadata` resolved the features with.
  cargoMetadataFeatureOptions,
}:
let
  inherit (args)
    pkgs
    lib
    crate2nixConfig
    crate2nixConfigFile
    ;

  crate2nixConfigLib' = crate2nixConfigLib { inherit lib crate2nixBuildRustCrateForPkgs; };

  # The modules of `crate2nixConfig` of users: the file's, then the
  # argument's.
  crate2nixConfigUserModules =
    lib.optional (
      crate2nixConfigFile != null
      && (
        builtins.pathExists crate2nixConfigFile
        # A missing default file is fine, a passed one isn't.
        || (
          cargoNixArgs ? crate2nixConfigFile
          && throw "crate2nix: crate2nixConfigFile ${toString crate2nixConfigFile} does not exist."
        )
      )
    ) crate2nixConfigFile
    ++ builtins.filter (module: module != { }) (lib.toList crate2nixConfig);

  # Whether there are such modules. Without, nothing is evaluated.
  crate2nixConfigUsed = crate2nixConfigUserModules != [ ];

  # The values of the options for settings of the whole build
  # (`crate2nixConfigLib.argumentOptions`) without modules, and their
  # defaults with modules: the arguments of Cargo.nix that are options, and
  # the defaults of the others.
  crate2nixConfigArguments = {
    inherit (args)
      rootFeatures
      targetFeatures
      extraTargetFlags
      buildRustCrateForPkgs
      defaultCrateOverrides
      ;
    # How the features of dependencies are unified between workspace
    # members, see the `featureUnification` option.
    featureUnification = "package";
    inherit resolverVersion;
    cargoProfile = null;
    testCargoProfile = null;
    benchCargoProfile = "bench";
    cargoProfiles = { };
    applyCargoProfiles = null;
    cargoProfileDefaults = false;
    dotCargoConfig = null;
    inherit localCratesSrc;
    localCratesFileset = null;
    skipNestedCrates = false;
  };

  # The modules, and the arguments as definitions: passed arguments beat
  # the modules, the modules beat the defaults. nixpkgs' crate overrides of
  # `pkgs`, which `callPackage` always passes, count as not passed. The
  # deprecated `release` decides the profile if `cargoProfile` is null:
  # passed, it beats the modules' `cargoProfile`.
  crate2nixConfigModules = crate2nixConfigUserModules ++ [
    (crate2nixConfigLib'.argumentsModule {
      values = crate2nixConfigArguments;
      passed = builtins.mapAttrs (name: value: cargoNixArgs ? ${name}) crate2nixConfigArguments // {
        cargoProfile = cargoNixArgs ? release;
        defaultCrateOverrides =
          cargoNixArgs ? defaultCrateOverrides
          && !(crate2nixConfigLib'.isNixpkgsDefaultCrateOverrides pkgs args.defaultCrateOverrides);
      };
    })
  ];

  # The evaluated modules for the package set of the target.
  crate2nixConfigTargetEvaluation = crate2nixConfigLib'.evaluate {
    modules = crate2nixConfigModules;
    inherit pkgs;
  };

  # The values of the arguments that are options: from the config, if there
  # are modules.
  crate2nixConfigArgumentValues =
    if crate2nixConfigUsed then
      crate2nixConfigLib'.argumentValues crate2nixConfigTargetEvaluation.config
    else
      crate2nixConfigArguments;

  inherit (crate2nixConfigArgumentValues)
    rootFeatures
    featureUnification
    defaultCrateOverrides
    ;

  members = workspaceMembers;

  /*
    The data of a crate as the library uses it, from its compact form in
    Cargo.nix:

    * A dependency that is just a string, the name of a crate whose package
      id is its name, is `{ name; packageId; }`.
    * `localCrate = "<path>"`, the path of a local crate relative to
      `localCratesSrc`, is `{ relativePath; src = localCratesSrc
      relativePath; }`, and a local crate gets `src`, its source with the
      default filter. (With `localCratesFileset`, it is built from
      `internal.filesetLocalCrateSrc` instead.) With `skipNestedCrates`,
      `nestedCrates`, the directories of the local crates inside the crate,
      move into `localCrate`, so that they are not part of its source.
  */
  # Whether the nested crates of the crate `packageId` are left out of its
  # source: its `crates.<key>.skipNestedCrates`, else the option of the
  # whole build.
  skipNestedCratesOf =
    packageId:
    let
      ofCrate =
        if crate2nixConfigUsed then
          internal.crate2nixConfigResolved.skipNestedCratesFor packageId
        else
          null;
    in
    if ofCrate != null then ofCrate else crate2nixConfigArgumentValues.skipNestedCrates;

  normalizeCrate =
    packageId: crate:
    let
      dependency =
        d:
        if builtins.isString d then
          {
            name = d;
            packageId = d;
          }
        else
          d;
      dependencies =
        kind: lib.optionalAttrs (crate ? ${kind}) { ${kind} = map dependency crate.${kind}; };
      localCrate =
        (
          if builtins.isString crate.localCrate then
            {
              relativePath = crate.localCrate;
              src = crate2nixConfigArgumentValues.localCratesSrc crate.localCrate;
            }
          else
            crate.localCrate
        )
        // lib.optionalAttrs (crate ? nestedCrates && skipNestedCratesOf packageId) {
          inherit (crate) nestedCrates;
        };
    in
    removeAttrs crate [ "nestedCrates" ]
    // dependencies "dependencies"
    // dependencies "buildDependencies"
    // dependencies "devDependencies"
    // lib.optionalAttrs (crate ? localCrate) {
      inherit localCrate;
      src = lib.cleanSourceWith {
        filter = internal.localCrateSourceFilter localCrate;
        src = localCrate.src;
      };
    };

  registryHashes = registries;
  workspaceMemberIds = builtins.attrValues members;

  # The functions of crate2nix's library for the data, and the data.
  internal =
    cargoNixInternal ({
      inherit (args)
        pkgs
        fetchurl
        lib
        stdenv
        strictDeprecation
        release
        ;
      inherit (crate2nixConfigArgumentValues)
        buildRustCrateForPkgs
        defaultCrateOverrides
        rootFeatures
        featureUnification
        targetFeatures
        extraTargetFlags
        cargoProfile
        testCargoProfile
        benchCargoProfile
        cargoProfiles
        applyCargoProfiles
        cargoProfileDefaults
        resolverVersion
        localCratesFileset
        dotCargoConfig
        ;
      inherit
        crate2nixConfigModules
        crate2nixConfigUsed
        crate2nixConfigTargetEvaluation
        ;
      crate2nixConfigLib = crate2nixConfigLib';
      inherit (internal)
        crates
        workspaceMemberIds
        profilesFromCargoToml
        dotCargoConfigDirs
        dotCargoConfigLib
        cargoMetadataFeatureOptions
        ;
    })
    // {
      crates = builtins.mapAttrs normalizeCrate crates;
      inherit
        workspaceMemberIds
        cargoMetadataFeatureOptions
        profilesFromCargoToml
        dotCargoConfigDirs
        ;
      dotCargoConfigLib = dotCargoConfigLib { inherit lib; };
      crate2nixConfigLib = crate2nixConfigLib';
    };

  # The attributes of a workspace member or the root crate (`rootCrate`,
  # `workspaceMembers.<name>`). See
  # https://nix-community.github.io/crate2nix/30_building/10_building_binaries/
  memberAttrs = packageId: {
    inherit packageId;
    # The derivation building the crate. Override the features with
    # `build.override { features = [ "default" "feature1" ... ]; }`.
    build = internal.buildRustCrateWithFeatures {
      inherit packageId;
    };
    # The test executables of the crate, built with its dev-dependencies but
    # not run, in tests/, and tests.json with their targets. Overridable like
    # `build`.
    testBuildOnly = internal.buildRustCrateWithFeatures {
      inherit packageId;
      buildTests = true;
    };
    # The examples of the crate, built with its dev-dependencies, in
    # examples/, like `cargo build --examples`. Needs crate2nix's
    # buildRustCrate. See
    # https://nix-community.github.io/crate2nix/37_testing/40_examples_and_benches/
    examplesBuild = internal.memberExamplesBuild packageId;
    # The benchmark executables of the crate, not run, in benches/, like
    # `cargo bench --no-run`, with the profile of `benchCargoProfile`.
    benchesBuild = internal.memberBenchesBuild packageId;
    # The API docs of the crate, generated with rustdoc into share/doc, like
    # `cargo doc --no-deps` (`doc`) and `cargo doc` (`docWithDependencies`,
    # also those of its normal dependencies), with the `doc` settings of
    # crate2nixConfig. Need crate2nix's buildRustCrate.
    doc = internal.memberDoc packageId;
    docWithDependencies = internal.memberDocWithDependencies packageId;
    # The checks that crate2nixConfig enables (`checks.<name>.enable`), e.g.
    # `checks.tests`: derivations of their own, never part of `build`.
    checks = internal.memberChecks packageId;
    # A derivation that runs selected tests of `testBuildOnly` with the
    # default runner: `runTests { kinds ? [ "lib" "bins" "integration" ];
    # targets ? null; inputs; env; flags; preRun; postRun; engine; name; }`, with the
    # settings of crate2nixConfig's `test.run` and then these.
    runTests = internal.memberRunTests packageId;
    # A program that runs the tests of `testBuildOnly` in the crate's
    # directory in your checkout, e.g. to update snapshots:
    # `nix run .#…testRunner -- <test args>`.
    testRunner = internal.memberTestRunner packageId;
    # For the `inputsFrom` of a dev shell (`mkShell`): the toolchain and the
    # inputs and environment variables of the crate and of all its
    # dependencies, with those of its tests, as they are built with. See
    # https://nix-community.github.io/crate2nix/30_building/60_dev_shell/
    devInputs = internal.devInputsOf {
      name = "${internal.crates.${packageId}.crateName}-dev-inputs";
      packageIds = [ packageId ];
    };
    # Debug support which might change between releases. File a bug if you
    # depend on any for non-debug work!
    debug = internal.debugCrate { inherit packageId; };
  };

  crateGraph =
    {
      roots ? {
        build = lib.unique (lib.optional (rootPackageId != null) rootPackageId ++ workspaceMemberIds);
        test = [ ];
      },
      features ? rootFeatures,
    }:
    internal.sharedRootGraphs {
      inherit roots features;
      # No crate builder is invoked when exporting the graph.
      buildRustCrateForPkgsFunc = _: throw "crateGraph must not instantiate crate builds";
      exportGraph = true;
    };

  # The public attributes, which depend on the members.
  public = rec {
    workspaceMembers = builtins.mapAttrs (_: memberAttrs) members;

    # The checks of all workspace members, for a flake's `checks`:
    # `"<member>-<check>"`, e.g. `my_server-tests`.
    checks = internal.flatChecks workspaceMembers;

    # The checks of all workspace members in one derivation that links them,
    # e.g. `nix build -f Cargo.nix allWorkspaceMembersChecks`.
    #
    # `allWorkspaceMembersChecks.checks` are the same derivations as `checks`,
    # by the same names, but all members share the derivations of the crates
    # they have in common, also between the builds and the tests of a member
    # (`internal.sharedMemberChecks`). That makes evaluating all checks much
    # cheaper with featureUnification = "package", e.g. for `nix flake check`
    # with `checks = cargoNix.allWorkspaceMembersChecks.checks;`, but
    # evaluating any one of them evaluates the crate graphs of all members:
    # to build a single check, `checks` is faster.
    allWorkspaceMembersChecks =
      let
        checks = internal.sharedMemberChecks (builtins.mapAttrs (_: m: m.packageId) workspaceMembers);
      in
      pkgs.linkFarm "all-workspace-members-checks" checks // { inherit checks; };

    # The test executables of all workspace members, not run, in one
    # derivation that links them by member name, e.g.
    # `nix build -f Cargo.nix allWorkspaceMembersTestBuildOnly`.
    #
    # `allWorkspaceMembersTestBuildOnly.members.<name>` is the same derivation
    # as `workspaceMembers.<name>.testBuildOnly`, but all members share the
    # derivations of the crates they have in common
    # (`internal.sharedMemberTestBuilds`), as with `allWorkspaceMembers`:
    # evaluating any one of them evaluates the test graphs of all members, so
    # to build a single one, `testBuildOnly` is faster.
    # Members use `rootFeatures`; there is no per-member `.override`.
    allWorkspaceMembersTestBuildOnly =
      let
        members = internal.sharedMemberTestBuilds (builtins.mapAttrs (_: m: m.packageId) workspaceMembers);
      in
      pkgs.linkFarm "all-workspace-members-test-build-only" members // { inherit members; };

    # The `devInputs` of all workspace members together, for a dev shell for
    # the whole workspace.
    allWorkspaceMembersDevInputs = internal.devInputsOf {
      name = "all-workspace-members-dev-inputs";
      packageIds = workspaceMemberIds;
    };

    # The API docs of all workspace members and of their normal
    # dependencies in one tree, in share/doc, like `cargo doc --workspace`,
    # e.g. `nix build -f Cargo.nix allWorkspaceMembersDoc`. The features are
    # resolved once for all members, each with its `doc.features`; with
    # featureUnification = "workspace" and the features of `build`, the
    # docs share the crate derivations of `build`. Of the crates with the
    # same library name, a member wins. `index.html` redirects to the docs
    # of the root crate, if any, otherwise it lists the members. Needs
    # crate2nix's buildRustCrate. See
    # https://nix-community.github.io/crate2nix/30_building/50_api_docs/
    allWorkspaceMembersDoc = internal.workspaceDoc {
      packageIds = builtins.map (m: m.packageId) (builtins.attrValues workspaceMembers);
      inherit rootPackageId;
    };

    # The `config.json` of the alternative registries, by URL.
    registries = builtins.mapAttrs (
      url: sha256:
      builtins.fromJSON (
        builtins.readFile (
          args.fetchurl {
            url = "${url}/config.json";
            inherit sha256;
          }
        )
      )
    ) registryHashes;

    # A derivation that joins the outputs of all workspace members together.
    #
    # `allWorkspaceMembers.members."${crateName}"` is the derivation of a
    # single member, identical to workspaceMembers."${crateName}".build. All
    # members share the derivations of the crates they have in common, which
    # makes evaluating many members much cheaper than evaluating each
    # `.build`:
    #
    # * With featureUnification = "workspace" (or "metadata"), all members'
    #   builds share one lazily memoized crate table anyway
    #   (`internal.workspaceBuiltRustCrates`).
    # * Otherwise `internal.builtRustCratesForRoots` resolves the features of
    #   all members and instantiates each distinct crate once; evaluating
    #   any one member then resolves the dependency graphs of all of them.
    #
    # Members use `rootFeatures`; there is no per-member `.override`.
    allWorkspaceMembers =
      let
        members =
          let
            builtByPackageId =
              if featureUnification != "package" then
                builtins.mapAttrs (
                  packageId: _:
                  (internal.rootGraphOf internal.crates packageId internal.workspaceBuiltRustCrates.build)
                  .crates.${packageId}
                ) internal.crates
              else
                internal.builtRustCratesForRoots {
                  packageIds = builtins.map (m: m.packageId) (builtins.attrValues workspaceMembers);
                  features = rootFeatures;
                  buildRustCrateForPkgsFunc = internal.buildRustCrateForPkgsWithOverrides defaultCrateOverrides;
                  runTests = false;
                };
          in
          builtins.mapAttrs (_: m: builtByPackageId.${m.packageId}) workspaceMembers;
      in
      pkgs.symlinkJoin {
        name = "all-workspace-members";
        paths = builtins.attrValues members;
        passthru = { inherit members; };
      };
  };
in
lib.optionalAttrs (rootPackageId != null) {
  rootCrate = memberAttrs rootPackageId;
}
// lib.optionalAttrs (members != { }) {
  inherit (public)
    workspaceMembers
    checks
    allWorkspaceMembersChecks
    allWorkspaceMembersTestBuildOnly
    allWorkspaceMembersDevInputs
    allWorkspaceMembersDoc
    ;
}
// lib.optionalAttrs (registryHashes != null) {
  inherit (public) registries;
}
// {
  inherit (public) allWorkspaceMembers;

  # The resolved crate graph for the selected roots and this configuration.
  inherit crateGraph;

  # The graph of all workspace members (and the root crate) as a JSON file.
  crateGraphJson = pkgs.writeText "crate-graph.json" (builtins.toJSON (crateGraph { }));

  # The `rust-project.json` for rust-analyzer, as a derivation, e.g.
  # `nix build -f Cargo.nix rustProjectJson -o rust-project.json` in the
  # workspace root: the crate graph with the sources of the dependencies and
  # the build script results and proc-macros that Nix built. See
  # https://nix-community.github.io/crate2nix/30_building/70_rust_analyzer/
  rustProjectJson = internal.rustProjectJsonFor { inherit localCratesSrc; };

  # The files of a local crate that are part of its source by default, as a
  # `lib.fileset`. Takes the same argument as `localCratesFileset`, e.g. to
  # extend it:
  #
  #   localCratesFileset = crate: lib.fileset.difference
  #     (cargoNix.defaultLocalCratesFileset crate)
  #     (lib.fileset.fileFilter (file: file.hasExt "md") crate.src);
  inherit (internal) defaultLocalCratesFileset;

  # The evaluated `crate2nixConfig`, for inspection, e.g.
  # `nix eval -f Cargo.nix crate2nixConfig.crates --apply builtins.attrNames`.
  crate2nixConfig = internal.crate2nixConfigResolved.config;

  # The settings of `crate2nixConfig` for each crate, merged from the layers
  # that apply to it, by `"<name>@<version>"` and variant (`normal`,
  # `buildPlatform`, `tests`, `buildPlatformTests`), e.g.
  # `nix eval -f Cargo.nix 'crate2nixConfigCrates."serde@1.0.228".normal'`.
  crate2nixConfigCrates = internal.crate2nixConfigResolved.byCrate;

  # The layers of `crate2nixConfig` (`allCrates`, `localCrates`,
  # `dependencyCrates`, `crates.<key>`), each evaluated on its own: the
  # settings as written, before merging them per crate.
  crate2nixConfigLayers = internal.crate2nixConfigResolved.layers;

  # "Internal" ("private") attributes that may change in every new version
  # of crate2nix: the functions of the library and the data of Cargo.nix.
  inherit internal;
}
