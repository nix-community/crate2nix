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

  crate2nixConfigLib' = crate2nixConfigLib { inherit lib; };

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
    cargoProfiles = { };
    applyCargoProfiles = null;
    cargoProfileDefaults = false;
    dotCargoConfig = null;
    inherit localCratesSrc;
    localCratesFileset = null;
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
      `internal.filesetLocalCrateSrc` instead.)
  */
  normalizeCrate =
    crate:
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
        if builtins.isString crate.localCrate then
          {
            relativePath = crate.localCrate;
            src = crate2nixConfigArgumentValues.localCratesSrc crate.localCrate;
          }
        else
          crate.localCrate;
    in
    crate
    // dependencies "dependencies"
    // dependencies "buildDependencies"
    // dependencies "devDependencies"
    // lib.optionalAttrs (crate ? localCrate) {
      inherit localCrate;
      src = lib.cleanSourceWith {
        filter = internal.sourceFilter;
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
      buildRustCrate = null;
    })
    // {
      crates = builtins.mapAttrs (_: normalizeCrate) crates;
      inherit
        workspaceMemberIds
        cargoMetadataFeatureOptions
        profilesFromCargoToml
        dotCargoConfigDirs
        ;
      dotCargoConfigLib = dotCargoConfigLib { inherit lib; };
      crate2nixConfigLib = crate2nixConfigLib';
    };

  # The attributes of a workspace member or the root crate.
  memberAttrs = packageId: {
    inherit packageId;
    build = internal.buildRustCrateWithFeatures {
      inherit packageId;
    };
    testBuildOnly = internal.buildRustCrateWithFeatures {
      inherit packageId;
      buildTests = true;
    };
    checks = internal.memberChecks packageId;
    runTests = internal.memberRunTests packageId;
    testRunner = internal.memberTestRunner packageId;
    debug = internal.debugCrate { inherit packageId; };
  };

  # The public attributes, which depend on the members.
  public = rec {
    workspaceMembers = builtins.mapAttrs (_: memberAttrs) members;

    # The checks of all workspace members, for a flake's `checks`:
    # `"<member>-<check>"`, e.g. `my_server-tests`.
    checks = internal.flatChecks workspaceMembers;

    # The checks of all workspace members in one derivation that links them,
    # see `allWorkspaceMembersChecks` in Cargo.nix.
    allWorkspaceMembersChecks =
      let
        checks = internal.sharedMemberChecks (builtins.mapAttrs (_: m: m.packageId) workspaceMembers);
      in
      pkgs.linkFarm "all-workspace-members-checks" checks // { inherit checks; };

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

    # A derivation that joins the outputs of all workspace members together,
    # see `allWorkspaceMembers` in Cargo.nix.
    allWorkspaceMembers =
      let
        members =
          let
            builtByPackageId =
              if featureUnification != "package" then
                internal.workspaceBuiltRustCrates.build.crates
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
  inherit (public) workspaceMembers checks allWorkspaceMembersChecks;
}
// lib.optionalAttrs (registryHashes != null) {
  inherit (public) registries;
}
// {
  inherit (public) allWorkspaceMembers;
  inherit (internal) defaultLocalCratesFileset;
  crate2nixConfig = internal.crate2nixConfigResolved.config;
  crate2nixConfigCrates = internal.crate2nixConfigResolved.byCrate;
  crate2nixConfigLayers = internal.crate2nixConfigResolved.layers;
  inherit internal;
}
