#
# crate2nix/default.nix (excerpt start)
#{#
{ pkgs
, fetchurl
, lib
, stdenv
, buildRustCrate
, buildRustCrateForPkgs ? if buildRustCrate != null then
    lib.warn "`buildRustCrate` is deprecated, use `buildRustCrateForPkgs` instead" (_: buildRustCrate)
  else
    pkgs: pkgs.buildRustCrate
, defaultCrateOverrides
, strictDeprecation ? true
, crates ? { }
, rootFeatures ? [ ]
, featureUnification ? "package"
, workspaceMemberIds ? [ ]
, targetFeatures ? [ ]
, extraTargetFlags ? { }
, release ? true
,
}:
rec {
  # #}

  /*
    Target (platform) data for conditional dependencies.
    This corresponds roughly to what buildRustCrate is setting.
  */
  makeDefaultTarget = platform: {
    name = platform.rust.rustcTarget;

    unix = platform.isUnix;
    windows = platform.isWindows;
    fuchsia = true;
    test = false;

    inherit (platform.rust.platform)
      arch
      os
      vendor
      ;
    family = platform.rust.platform.target-family;
    env = "gnu";
    endian = if platform.parsed.cpu.significantByte.name == "littleEndian" then "little" else "big";
    pointer_width = toString platform.parsed.cpu.bits;
    debug_assertions = false;
  } // extraTargetFlags;

  registryUrl =
    { registries
    , url
    , crate
    , version
    , sha256
    ,
    }:
    let
      dl = registries.${url}.dl;
      tmpl = [
        "{crate}"
        "{version}"
        "{prefix}"
        "{lowerprefix}"
        "{sha256-checksum}"
      ];
    in
    with lib.strings;
    if lib.lists.any (i: hasInfix "{}" dl) tmpl then
      let
        prefix =
          if builtins.stringLength crate == 1 then
            "1"
          else if builtins.stringLength crate == 2 then
            "2"
          else
            "${builtins.substring 0 2 crate}/${builtins.substring 2 (builtins.stringLength crate - 2) crate}";
      in
      builtins.replaceStrings tmpl [
        crate
        version
        prefix
        (lib.strings.toLower prefix)
        sha256
      ]
    else
      "${dl}/${crate}/${version}/download";

  # Filters common temp files and build files.
  # TODO(pkolloch): Substitute with gitignore filter
  sourceFilter =
    name: type:
    let
      baseName = builtins.baseNameOf (builtins.toString name);
    in
      !(
        # Filter out git
        baseName == ".gitignore"
        || (type == "directory" && baseName == ".git")

        # Filter out build results
        || (
          type == "directory"
          && (
            baseName == "target"
            || baseName == "_site"
            || baseName == ".sass-cache"
            || baseName == ".jekyll-metadata"
            || baseName == "build-artifacts"
          )
        )

        # Filter out nix-build result symlinks
        || (type == "symlink" && lib.hasPrefix "result" baseName)

        # Filter out IDE config
        || (type == "directory" && (baseName == ".idea" || baseName == ".vscode"))
        || lib.hasSuffix ".iml" baseName

        # Filter out nix build files
        || baseName == "Cargo.nix"

        # Filter out editor backup / swap files.
        || lib.hasSuffix "~" baseName
        || builtins.match "^\\.sw[a-z]$$" baseName != null
        || builtins.match "^\\..*\\.sw[a-z]$$" baseName != null
        || lib.hasSuffix ".tmp" baseName
        || lib.hasSuffix ".bak" baseName
        || baseName == "tests.nix"
      );

  /*
    Returns a crate which depends on successful test execution
    of crate given as the second argument.

    testCrateFlags: list of flags to pass to the test exectuable
    testInputs: list of packages that should be available during test execution
  */
  crateWithTest =
    { crate
    , testCrate
    , testCrateFlags
    , testInputs
    , testPreRun
    , testPostRun
    , useNextest ? false
    ,
    }:
      assert builtins.typeOf testCrateFlags == "list";
      assert builtins.typeOf testInputs == "list";
      assert builtins.typeOf testPreRun == "string";
      assert builtins.typeOf testPostRun == "string";
      assert builtins.typeOf useNextest == "bool";
      let
        # override the `crate` so that it will build and execute tests instead of
        # building the actual lib and bin targets We just have to pass `--test`
        # to rustc and it will do the right thing.  We execute the tests and copy
        # their log and the test executables to $out for later inspection.
        test =
          let
            drv = testCrate.override (_: {
              buildTests = true;
            });
            # If the user hasn't set any pre/post commands, we don't want to
            # insert empty lines. This means that any existing users of crate2nix
            # don't get a spurious rebuild unless they set these explicitly.
            testCommand = pkgs.lib.concatStringsSep "\n" (
              pkgs.lib.filter (s: s != "") [
                testPreRun
                "$f $testCrateFlags 2>&1 | tee -a $out"
                testPostRun
              ]
            );
          in
          pkgs.stdenvNoCC.mkDerivation {
            name = "run-tests-${testCrate.name}";

            inherit (crate) src;

            inherit testCrateFlags;

            dontInstall = true;

            buildInputs = testInputs;

            nativeBuildInputs = lib.optionals useNextest [
              pkgs.cargo-nextest
            ];

            buildPhase = ''
              set -e
              export RUST_BACKTRACE=1

              # build outputs
              testRoot=target/debug
              mkdir -p $testRoot

              # executables of the crate
              # we copy to prevent std::env::current_exe() to resolve to a store location
              for i in ${crate}/bin/*; do
                cp -r "$i" "$testRoot"
              done
              chmod +w -R .

              # test harness executables are suffixed with a hash, like cargo does
              # this allows to prevent name collision with the main
              # executables of the crate
              hash=$(basename $out)
              for file in ${drv}/tests/*; do
                f=$testRoot/$(basename $file)-$hash
                cp $file $f
                ${if useNextest then "" else testCommand}
              done
            '' + lib.optionalString useNextest ''

              # Generate synthetic cargo and nextest metadata to run
              # pre-built test binaries via cargo-nextest.
              crateName="${testCrate.crateName or testCrate.name}"
              pkgId="$crateName 0.0.0 (path+file://$(pwd))"

              # Minimal cargo metadata
              cat > cargo-metadata.json <<CARGO_META_EOF
              {"packages":[{"name":"$crateName","version":"0.0.0","id":"$pkgId","manifest_path":"$(pwd)/Cargo.toml","targets":[],"features":{},"dependencies":[],"edition":"2021","source":null}],"workspace_members":["$pkgId"],"workspace_default_members":["$pkgId"],"resolve":null,"target_directory":"$(pwd)/target","version":1,"workspace_root":"$(pwd)"}
              CARGO_META_EOF

              # Nextest binaries metadata
              printf '{"rust-build-meta":{"target-directory":"%s/target","base-output-directories":["debug"],"non-test-binaries":{},"linked-paths":[]},"rust-binaries":{' \
                "$(pwd)" > binaries-metadata.json

              first=true
              for file in ${drv}/tests/*; do
                name=$(basename "$file")
                binPath=$(pwd)/$testRoot/$name-$hash
                if [ "$first" = true ]; then
                  first=false
                else
                  printf ',' >> binaries-metadata.json
                fi
                printf '"%s::test/%s":{"binary-id":"%s::test/%s","binary-name":"%s","package-id":"%s","kind":"test","binary-path":"%s","build-platform":"target"}' \
                  "$crateName" "$name" "$crateName" "$name" "$name" "$pkgId" "$binPath" >> binaries-metadata.json
              done
              printf '}}' >> binaries-metadata.json

              ${testPreRun}
              cargo-nextest nextest run \
                --binaries-metadata "$(pwd)/binaries-metadata.json" \
                --cargo-metadata "$(pwd)/cargo-metadata.json" \
                --workspace-remap "$(pwd)" \
                $testCrateFlags 2>&1 | tee -a $out
              ${testPostRun}
            '';
          };
      in
      pkgs.runCommand "${crate.name}-linked"
        {
          inherit (crate) outputs crateName meta;
          passthru = (crate.passthru or { }) // {
            inherit test;
          };
        }
        (
          lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
            echo tested by ${test}
          ''
          + ''
            ${lib.concatMapStringsSep "\n" (output: "ln -s ${crate.${output}} ${"$"}${output}") crate.outputs}
          ''
        );

  # A restricted overridable version of builtRustCratesWithFeatures.
  buildRustCrateWithFeatures =
    { packageId
    , features ? rootFeatures
    , crateOverrides ? defaultCrateOverrides
    , buildRustCrateForPkgsFunc ? null
    , runTests ? false
    , testCrateFlags ? [ ]
    , testInputs ? [ ]
    , # Any command to run immediately before a test is executed.
      testPreRun ? ""
    , # Any command run immediately after a test is executed.
      testPostRun ? ""
    , # Use cargo-nextest to run tests instead of running test binaries directly.
      useNextest ? false
    ,
    }:
    lib.makeOverridable
      (
        { features
        , crateOverrides
        , runTests
        , testCrateFlags
        , testInputs
        , testPreRun
        , testPostRun
        , useNextest
        ,
        }:
        let
          buildRustCrateForPkgsFuncOverriden =
            if buildRustCrateForPkgsFunc != null then
              buildRustCrateForPkgsFunc
            else
              (
                if crateOverrides == pkgs.defaultCrateOverrides then
                  buildRustCrateForPkgs
                else
                  pkgs:
                  (buildRustCrateForPkgs pkgs).override {
                    defaultCrateOverrides = crateOverrides;
                  }
              );
          builtRustCrates = builtRustCratesWithFeatures {
            inherit packageId features;
            buildRustCrateForPkgsFunc = buildRustCrateForPkgsFuncOverriden;
            runTests = false;
          };
          builtTestRustCrates = builtRustCratesWithFeatures {
            inherit packageId features;
            buildRustCrateForPkgsFunc = buildRustCrateForPkgsFuncOverriden;
            runTests = true;
          };
          drv = builtRustCrates.crates.${packageId};
          testDrv = builtTestRustCrates.crates.${packageId};
          derivation =
            if runTests then
              crateWithTest
                {
                  crate = drv;
                  testCrate = testDrv;
                  inherit
                    testCrateFlags
                    testInputs
                    testPreRun
                    testPostRun
                    useNextest
                    ;
                }
            else
              drv;
        in
        derivation
      )
      {
        inherit
          features
          crateOverrides
          runTests
          testCrateFlags
          testInputs
          testPreRun
          testPostRun
          useNextest
          ;
      };

  /*
    Returns an attr set with packageId mapped to the result of buildRustCrateForPkgsFunc
    for the corresponding crate.
  */
  builtRustCratesWithFeatures =
    { packageId
    , features
    , crateConfigs ? crates
    , buildRustCrateForPkgsFunc
    , runTests
    , makeTarget ? makeDefaultTarget
    ,
    }@args:
      assert (builtins.isAttrs crateConfigs);
      assert (builtins.isString packageId);
      assert (builtins.isList features);
      assert (builtins.isAttrs (makeTarget stdenv.hostPlatform));
      assert (builtins.isBool runTests);
      assert (lib.assertOneOf "featureUnification" featureUnification [ "package" "workspace" ]);
      let
        rootPackageId = packageId;
        target = makeTarget stdenv.hostPlatform // {
          test = runTests;
        };
        # Every workspace member's build with rootFeatures and the defaults
        # resolves the same features: share them.
        usesWorkspaceMergedFeatures =
          features == rootFeatures
          && builtins.elem packageId workspaceMemberIds
          && !(args ? crateConfigs)
          && !(args ? makeTarget);
        mergedFeatures =
          if featureUnification == "package" then
            mergePackageFeatures (args // { inherit rootPackageId target; })
          else if usesWorkspaceMergedFeatures then
            if runTests then workspaceMergedFeatures.test else workspaceMergedFeatures.build
          else
            mergeWorkspaceFeatures {
              inherit
                crateConfigs
                packageId
                features
                target
                runTests
                ;
            };
        # Memoize built packages so that reappearing packages are only built once.
        builtByPackageIdByPkgs = mkBuiltByPackageIdByPkgs pkgs;
        mkBuiltByPackageIdByPkgs =
          pkgs:
          let
            self = {
              crates = lib.mapAttrs
                (
                  packageId: value: buildByPackageIdForPkgsImpl self pkgs packageId
                )
                crateConfigs;
              target = makeTarget pkgs.stdenv.hostPlatform;
              # Build-time dependency graph (for proc-macros and build
              # dependencies). When not cross-compiling it equals the host
              # graph, so reuse `self`; otherwise build it for
              # `pkgs.buildPackages`.
              build =
                if pkgs.stdenv.buildPlatform.config == pkgs.stdenv.hostPlatform.config then
                  self
                else
                  mkBuiltByPackageIdByPkgs pkgs.buildPackages;
            };
          in
          self;
        buildByPackageIdForPkgsImpl =
          self: pkgs: packageId:
          let
            features = mergedFeatures."${packageId}" or [ ];
            crateConfig' = crateConfigs."${packageId}";
            crateConfig = builtins.removeAttrs crateConfig' [
              "resolvedDefaultFeatures"
              "devDependencies"
            ];
            devDependencies = lib.optionals (runTests && packageId == rootPackageId) (
              crateConfig'.devDependencies or [ ]
            );
            # Enabled (platform- and feature-filtered) dependency lists, reused
            # for both derivation wiring and the crate renames below.
            enabledDependencies = filterEnabledDependencies {
              inherit features;
              inherit (self) target;
              dependencies = (crateConfig.dependencies or [ ]) ++ devDependencies;
            };
            enabledBuildDependencies = filterEnabledDependencies {
              inherit features;
              inherit (self.build) target;
              dependencies = crateConfig.buildDependencies or [ ];
            };
            dependencies = map
              (
                dependency:
                # proc_macro crates must be compiled for the build architecture
                if crateConfigs.${dependency.packageId}.procMacro or false then
                  self.build.crates.${dependency.packageId}
                else
                  self.crates.${dependency.packageId}
              )
              enabledDependencies;
            buildDependencies = map
              (dependency: self.build.crates.${dependency.packageId})
              enabledBuildDependencies;
            # Order (build dependencies, then normal dependencies) feeds the
            # crateRenames grouping below.
            dependenciesWithRenames =
              lib.filter (d: d ? "rename") (enabledBuildDependencies ++ enabledDependencies);
            # Crate renames have the form:
            #
            # {
            #    crate_name = [
            #       { version = "1.2.3"; rename = "crate_name01"; }
            #    ];
            #    # ...
            # }
            crateRenames =
              let
                grouped = lib.groupBy (dependency: dependency.name) dependenciesWithRenames;
                versionAndRename =
                  dep:
                  let
                    package = crateConfigs."${dep.packageId}";
                  in
                  {
                    inherit (dep) rename;
                    inherit (package) version;
                  };
              in
              lib.mapAttrs (name: builtins.map versionAndRename) grouped;
            # On Darwin, rustc gives dynamic libraries a relative install
            # name (target/lib/lib<name>-<hash>.dylib) and buildRustCrate does
            # not fix it, so binaries linked against them fail to load them.
            # fixDarwinDylibNames rewrites the install name to the store path.
            # It is passed as buildRustCrate's nativeBuildInputs argument, not
            # as a crate attribute, so that crate overrides which set
            # nativeBuildInputs cannot drop it.
            # https://github.com/nix-community/crate2nix/issues/116
            buildsDynamicLibrary = lib.any
              (crateType: crateType == "cdylib" || crateType == "dylib")
              (crateConfig.type or [ ]);
            fixDarwinDylibNames =
              drv:
              if pkgs.stdenv.hostPlatform.isDarwin && buildsDynamicLibrary && drv ? override then
                drv.override
                  (args: {
                    nativeBuildInputs = (args.nativeBuildInputs or [ ]) ++ [
                      pkgs.buildPackages.fixDarwinDylibNames
                    ];
                  })
              else
                drv;
          in
          fixDarwinDylibNames (buildRustCrateForPkgsFunc pkgs (
            crateConfig
            // {
              src =
                crateConfig.src or (fetchurl rec {
                  name = "${crateConfig.crateName}-${crateConfig.version}.tar.gz";
                  # https://www.pietroalbini.org/blog/downloading-crates-io/
                  # Not rate-limited, CDN URL.
                  url = "https://static.crates.io/crates/${crateConfig.crateName}/${crateConfig.crateName}-${crateConfig.version}.crate";
                  sha256 =
                    assert (lib.assertMsg (crateConfig ? sha256) "Missing sha256 for ${name}");
                    crateConfig.sha256;
                });
              extraRustcOpts =
                lib.lists.optional (targetFeatures != [ ])
                  "-C target-feature=${lib.concatMapStringsSep "," (x: "+${x}") targetFeatures}";
              inherit
                features
                dependencies
                buildDependencies
                crateRenames
                release
                ;
            }
          ));
      in
      builtByPackageIdByPkgs;

  # Returns the actual derivations for the given dependencies.
  dependencyDerivations =
    { buildByPackageId
    , features
    , dependencies
    , target
    ,
    }:
      assert (builtins.isList features);
      assert (builtins.isList dependencies);
      assert (builtins.isAttrs target);
      let
        enabledDependencies = filterEnabledDependencies {
          inherit dependencies features target;
        };
        depDerivation = dependency: buildByPackageId dependency.packageId;
      in
      map depDerivation enabledDependencies;

  /*
    Returns a sanitized version of val with all values substituted that cannot
    be serialized as JSON.
  */
  sanitizeForJson =
    val:
    if builtins.isAttrs val then
      lib.mapAttrs (n: sanitizeForJson) val
    else if builtins.isList val then
      builtins.map sanitizeForJson val
    else if builtins.isFunction val then
      "function"
    else
      val;

  # Returns various tools to debug a crate.
  debugCrate =
    { packageId
    , target ? makeDefaultTarget stdenv.hostPlatform
    ,
    }:
      assert (builtins.isString packageId);
      let
        debug = rec {
          # The built tree as passed to buildRustCrate.
          buildTree = buildRustCrateWithFeatures {
            buildRustCrateForPkgsFunc = _: lib.id;
            inherit packageId;
          };
          sanitizedBuildTree = sanitizeForJson buildTree;
          dependencyTree = sanitizeForJson (buildRustCrateWithFeatures {
            buildRustCrateForPkgsFunc = _: crate: {
              "01_crateName" = crate.crateName or false;
              "02_features" = crate.features or [ ];
              "03_dependencies" = crate.dependencies or [ ];
            };
            inherit packageId;
          });
          mergedPackageFeatures =
            if featureUnification == "workspace" then
              mergeWorkspaceFeatures { inherit packageId target; }
            else
              mergePackageFeatures {
                features = rootFeatures;
                inherit packageId target;
              };
          diffedDefaultPackageFeatures = diffDefaultPackageFeatures {
            inherit packageId target;
          };
        };
      in
      {
        internal = debug;
      };

  /*
    Returns differences between cargo default features and crate2nix default
    features.

    This is useful for verifying the feature resolution in crate2nix.
  */
  diffDefaultPackageFeatures =
    { crateConfigs ? crates
    , packageId
    , target
    ,
    }:
      assert (builtins.isAttrs crateConfigs);
      let
        prefixValues = prefix: lib.mapAttrs (n: v: { "${prefix}" = v; });
        mergedFeatures = prefixValues "crate2nix" (mergePackageFeatures {
          inherit crateConfigs packageId target;
          features = [ "default" ];
        });
        configs = prefixValues "cargo" crateConfigs;
        combined = lib.foldAttrs (a: b: a // b) { } [
          mergedFeatures
          configs
        ];
        onlyInCargo = builtins.attrNames (
          lib.filterAttrs (n: v: !(v ? "crate2nix") && (v ? "cargo")) combined
        );
        onlyInCrate2Nix = builtins.attrNames (
          lib.filterAttrs (n: v: (v ? "crate2nix") && !(v ? "cargo")) combined
        );
        differentFeatures = lib.filterAttrs
          (
            n: v:
              (v ? "crate2nix")
              && (v ? "cargo")
              && (v.crate2nix.features or [ ]) != (v."cargo".resolved_default_features or [ ])
          )
          combined;
      in
      builtins.toJSON {
        inherit onlyInCargo onlyInCrate2Nix differentFeatures;
      };

  /*
    Returns an attrset mapping packageId to the list of enabled features.

    If multiple paths to a dependency enable different features, the
    corresponding feature sets are merged. Features in rust are additive.
  */
  mergePackageFeatures =
    args: builtins.mapAttrs (_packageId: builtins.attrNames) (mergePackageFeaturesImpl args);

  /*
    Returns an attrset mapping packageId to the list of enabled features, like
    mergePackageFeatures, but resolved for all workspace members together, as
    cargo does with `resolver.feature-unification = "workspace"`.

    `packageId` (if it is not a member, it is added) is resolved with `features`,
    every other workspace member with `rootFeatures`. With `runTests`, the
    devDependencies of all of them are included, as `cargo test` at the
    workspace root does.
  */
  mergeWorkspaceFeatures =
    { crateConfigs ? crates
    , packageId ? null
    , features ? rootFeatures
    , target
    , runTests ? false
    , memberIds ? workspaceMemberIds
    ,
    }:
      assert (builtins.isList memberIds);
      let
        rootPackageIds = lib.unique (memberIds ++ lib.optional (packageId != null) packageId);
        mergeRoot =
          featuresByPackageId: rootPackageId:
          mergePackageFeaturesImpl {
            inherit
              crateConfigs
              featuresByPackageId
              rootPackageId
              target
              runTests
              ;
            packageId = rootPackageId;
            features = if rootPackageId == packageId then features else rootFeatures;
          };
      in
      builtins.mapAttrs (_packageId: builtins.attrNames) (lib.foldl' mergeRoot { } rootPackageIds);

  # mergeWorkspaceFeatures for the workspace members with rootFeatures on the
  # host platform, for normal builds and for test builds. Shared by the builds
  # of all workspace members with featureUnification = "workspace".
  workspaceMergedFeatures =
    let
      mergeFor =
        runTests:
        mergeWorkspaceFeatures {
          inherit runTests;
          target = makeDefaultTarget stdenv.hostPlatform // {
            test = runTests;
          };
        };
    in
    {
      build = mergeFor false;
      test = mergeFor true;
    };

  /*
    Core of the feature-resolution fixpoint. The cache (`featuresByPackageId`)
    maps each packageId to a feature *set* (an attrset `feature -> 1`) rather
    than a sorted list, so the fold merges with `//` and detects convergence
    with attrset equality instead of re-concatenating and re-sorting the
    accumulated feature list on every step. `mergePackageFeatures` projects the
    result back to canonical sorted lists.
  */
  mergePackageFeaturesImpl =
    { crateConfigs ? crates
    , packageId
    , rootPackageId ? packageId
    , features ? rootFeatures
    , dependencyPath ? [ crates.${packageId}.crateName ]
    , featuresByPackageId ? { }
    , target
    , # Adds devDependencies to the crate with rootPackageId.
      runTests ? false
    , ...
    }@args:
      assert (builtins.isAttrs crateConfigs);
      assert (builtins.isString packageId);
      assert (builtins.isString rootPackageId);
      assert (builtins.isList features);
      assert (builtins.isList dependencyPath);
      assert (builtins.isAttrs featuresByPackageId);
      assert (builtins.isAttrs target);
      assert (builtins.isBool runTests);
      let
        crateConfig = crateConfigs."${packageId}" or (builtins.throw "Package not found: ${packageId}");
        expandedFeatures = expandFeatures (crateConfig.features or { }) features;
        enabledFeatures = enableFeatures (crateConfig.dependencies or [ ]) expandedFeatures;
        depWithResolvedFeatures =
          dependency:
          let
            inherit (dependency) packageId;
            features = dependencyFeatures enabledFeatures dependency;
          in
          {
            inherit packageId features;
          };
        resolveDependencies =
          cache: path: dependencies:
            assert (builtins.isAttrs cache);
            assert (builtins.isList dependencies);
            let
              enabledDependencies = filterEnabledDependencies {
                inherit dependencies target;
                features = enabledFeatures;
              };
              directDependencies = map depWithResolvedFeatures enabledDependencies;
              foldOverCache = op: lib.foldl op cache directDependencies;
            in
            foldOverCache (
              cache:
              { packageId, features }:
              let
                cacheFeatures = cache.${packageId} or { };
                # `features` is the (small) incoming list; merge it into the set.
                combinedFeatures = cacheFeatures // listToSet features;
              in
              if cache ? ${packageId} && cacheFeatures == combinedFeatures then
                cache
              else
                mergePackageFeaturesImpl {
                  features = builtins.attrNames combinedFeatures;
                  featuresByPackageId = cache;
                  inherit
                    crateConfigs
                    packageId
                    target
                    runTests
                    rootPackageId
                    ;
                }
            );
        cacheWithSelf =
          let
            cacheFeatures = featuresByPackageId.${packageId} or { };
            combinedFeatures = cacheFeatures // listToSet enabledFeatures;
          in
          featuresByPackageId
          // {
            "${packageId}" = combinedFeatures;
          };
        cacheWithDependencies = resolveDependencies cacheWithSelf "dep" (
          crateConfig.dependencies or [ ]
          ++ lib.optionals (runTests && packageId == rootPackageId) (crateConfig.devDependencies or [ ])
        );
        cacheWithAll = resolveDependencies cacheWithDependencies "build" (
          crateConfig.buildDependencies or [ ]
        );
      in
      cacheWithAll;

  # Returns the enabled dependencies given the enabled features.
  filterEnabledDependencies =
    { dependencies
    , features
    , target
    ,
    }:
      assert (builtins.isList dependencies);
      assert (builtins.isList features);
      assert (builtins.isAttrs target);

      let
        # Identical for every dep in this call; build the predicate arg once.
        targetArgs = { inherit features target; };
      in
      lib.filter
        (
          dep:
          (dep.target or (features: true)) targetArgs
          && (!(dep.optional or false) || builtins.any (doesFeatureEnableDependency dep) features)
        )
        dependencies;

  # Returns whether the given feature should enable the given dependency.
  doesFeatureEnableDependency =
    dependency:
    # Callers partially apply this once per dependency, then test every feature,
    # so hoist the dep-invariant strings out of the per-feature comparison.
    let
      name = dependency.rename or dependency.name;
      depName = "dep:" + name;
      prefix = "${name}/";
      len = builtins.stringLength prefix;
    in
    feature:
    feature == name || feature == depName || builtins.substring 0 len feature == prefix;

  /*
    Returns the expanded features for the given inputFeatures by applying the
    rules in featureMap.

    featureMap is an attribute set which maps feature names to lists of further
    feature names to enable in case this feature is selected.
  */
  expandFeatures =
    featureMap: inputFeatures:
      assert (builtins.isAttrs featureMap);
      assert (builtins.isList inputFeatures);
      let
        # Transitive closure of `inputFeatures` under `featureMap`. `seen`
        # tracks already-expanded features so each is visited at most once;
        # this also breaks feature cycles (issue #209).
        expandFeaturesNoCycle =
          seen: features:
          builtins.foldl'
            (
              acc: feature:
              if acc ? ${feature} then
                acc
              else
                expandFeaturesNoCycle (acc // { ${feature} = 1; }) (featureMap.${feature} or [ ])
            )
            seen
            features;
        seen = expandFeaturesNoCycle { } inputFeatures;
      in
      sortedUnique (builtins.attrNames seen);

  /*
    This function adds optional dependencies as features if they are enabled
    indirectly by dependency features. This function mimics Cargo's behavior
    described in a note at:
    https://doc.rust-lang.org/nightly/cargo/reference/features.html#dependency-features
  */
  enableFeatures =
    dependencies: features:
      assert (builtins.isList features);
      assert (builtins.isList dependencies);
      let
        additionalFeatures = lib.concatMap
          (
            dependency:
              assert (builtins.isAttrs dependency);
              let
                enabled = builtins.any (doesFeatureEnableDependency dependency) features;
              in
              if (dependency.optional or false) && enabled then
                [ (dependency.rename or dependency.name) ]
              else
                [ ]
          )
          dependencies;
      in
      sortedUnique (features ++ additionalFeatures);

  /*
    Returns the actual features for the given dependency.

    features: The features of the crate that refers this dependency.
  */
  dependencyFeatures =
    features: dependency:
      assert (builtins.isList features);
      assert (builtins.isAttrs dependency);
      let
        defaultOrNil = if dependency.usesDefaultFeatures or true then [ "default" ] else [ ];
        explicitFeatures = dependency.features or [ ];
        additionalDependencyFeatures =
          let
            name = dependency.rename or dependency.name;
            stripPrefixMatch = prefix: s: if lib.hasPrefix prefix s then lib.removePrefix prefix s else null;
            extractFeature =
              feature:
              lib.findFirst (f: f != null) null (
                map (prefix: stripPrefixMatch prefix feature) [
                  (name + "/")
                  (name + "?/")
                ]
              );
            dependencyFeatures = lib.filter (f: f != null) (map extractFeature features);
          in
          dependencyFeatures;
      in
      defaultOrNil ++ explicitFeatures ++ additionalDependencyFeatures;

  # Builds a feature set (attrset `feature -> 1`) from a list of feature names.
  listToSet =
    features:
    builtins.listToAttrs (map (feature: { name = feature; value = 1; }) features);

  # Sorts and removes duplicates from a list of strings.
  sortedUnique =
    features:
      assert (builtins.isList features);
      # attrNames returns keys in ascending string order, so the result is
      # sorted and deduplicated. The feature-merge fixpoint relies on this
      # canonical order to detect convergence.
      builtins.attrNames (listToSet features);

  deprecationWarning =
    message: value:
    if strictDeprecation then
      builtins.throw "strictDeprecation enabled, aborting: ${message}"
    else
      builtins.trace message value;

  #
  # crate2nix/default.nix (excerpt end)
  #{#
}
# -#}
