{ lib, pkgs, crate2nix }:
let
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crates = {
    "pkg_root" = crate "root" {
      crateBin = [{ name = "root"; path = "src/main.rs"; requiredFeatures = [ ]; }];
      dependencies = [
        { name = "dep"; packageId = "pkg_dep"; }
        { name = "pm"; packageId = "pkg_pm"; }
        { name = "member_lib"; packageId = "pkg_member_lib"; }
      ];
      buildDependencies = [
        { name = "build_dep"; packageId = "pkg_build_dep"; }
      ];
    };
    "pkg_dep" = crate "dep" { };
    "pkg_pm" = crate "pm" { procMacro = true; };
    "pkg_build_dep" = crate "build_dep" { };
    "pkg_member_lib" = crate "member_lib" { };
  };
  # The cargo profiles as `crate2nix generate` writes them for a Cargo.toml
  # without profiles: the default of `profilesFromCargoToml` in default.nix.
  noProfiles = (pkgs.callPackage ./cargoNixInternal.nix { }).resolvedCargoProfiles;
  # Cargo's built-in settings of `dev` and `release`.
  builtinProfiles = (pkgs.callPackage ./cargoNixInternal.nix { }).cargoBuiltinProfiles;
  # The template functions as included in a Cargo.nix with these crates and
  # the profiles from Cargo.toml `profiles` (merged over the ones without
  # settings), called with `args`.
  #
  # Unless a test passes them, the profiles apply with cargo's built-in
  # defaults (`applyCargoProfiles = true; cargoProfileDefaults = true;`). The
  # tests from `testNotAppliedByDefault` on test the other modes.
  crate2nixWith = { profiles ? { }, ... }@args: pkgs.callPackage ./cargoNixInternal.nix ({
    inherit crates;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "pkg_root" "pkg_member_lib" ];
    profilesFromCargoToml = lib.recursiveUpdate noProfiles profiles;
    applyCargoProfiles = true;
    cargoProfileDefaults = true;
  } // builtins.removeAttrs args [ "profiles" ]);
  # Returns the config passed to `buildRustCrate` instead of a derivation.
  buildRustCrateForPkgsFunc = _: crateConfig: crateConfig;
  # The `buildRustCrate` arguments of the root crate and of its dependencies.
  builtWith =
    { runTests ? false, cargoProfile ? null, ... }@args:
    let
      root = ((crate2nixWith (builtins.removeAttrs args [ "runTests" "cargoProfile" ])).builtRustCratesWithFeatures ({
        packageId = "pkg_root";
        features = [ "default" ];
        inherit buildRustCrateForPkgsFunc runTests;
      } // lib.optionalAttrs (cargoProfile != null) { inherit cargoProfile; })).crates.pkg_root;
    in
    {
      inherit root;
      dep = builtins.elemAt root.dependencies 0;
      pm = builtins.elemAt root.dependencies 1;
      member_lib = builtins.elemAt root.dependencies 2;
      build_dep = builtins.head root.buildDependencies;
    };
  opts = args: lib.mapAttrs (_: c: c.extraRustcOpts) (builtWith args);
  # `codegenUnits` and `extraRustcOptsForBuildRs` are null if not passed to
  # buildRustCrate.
  profileAttrs = c: {
    inherit (c) release extraRustcOpts;
    codegenUnits = c.codegenUnits or null;
    extraRustcOptsForBuildRs = c.extraRustcOptsForBuildRs or null;
  };

  releaseOpts = [
    "-C opt-level=3"
    "-C debuginfo=0"
    "-C debug-assertions=off"
    "-C overflow-checks=off"
    "-C strip=debuginfo"
  ];
  devOpts = [
    "-C opt-level=0"
    "-C debuginfo=2"
    "-C debug-assertions=on"
    "-C overflow-checks=on"
  ];
  noBitcode = [ "-C embed-bitcode=no" ];
  # The flags that profiles give without `cargoProfileDefaults`, too.
  releaseChecks = [ "-C debug-assertions=off" "-C overflow-checks=off" ];
  devChecks = [ "-C debug-assertions=on" "-C overflow-checks=on" ];
  buildScript = opts: opts ++ [ "-C codegen-units=16" "-C embed-bitcode=no" ];
in
{
  testReleaseByDefault = {
    expr = profileAttrs (builtWith { }).root;
    expected = {
      release = true;
      codegenUnits = 16;
      extraRustcOpts = releaseOpts ++ noBitcode;
      extraRustcOptsForBuildRs = buildScript releaseOpts;
    };
  };

  testDevWithReleaseFalse = {
    expr = profileAttrs (builtWith { release = false; }).dep;
    expected = {
      release = false;
      codegenUnits = 16;
      extraRustcOpts = devOpts ++ noBitcode;
      extraRustcOptsForBuildRs = buildScript devOpts;
    };
  };

  # `cargoProfile` wins over `release`.
  testCargoProfileWinsOverRelease = {
    expr = (opts { release = false; cargoProfile = "release"; }).dep;
    expected = releaseOpts ++ noBitcode;
  };

  testCargoProfileArgument = {
    expr = (opts { cargoProfile = "dev"; }).dep;
    expected = devOpts ++ noBitcode;
  };

  # The `cargoProfile` option (an argument of the internal library).
  testDefaultCargoProfile = {
    expr = ((crate2nixWith { cargoProfile = "dev"; release = true; }).builtRustCratesWithFeatures {
      packageId = "pkg_root";
      features = [ "default" ];
      inherit buildRustCrateForPkgsFunc;
      runTests = false;
    }).crates.pkg_dep.extraRustcOpts;
    expected = devOpts ++ noBitcode;
  };

  # Tests are built with the `test` profile instead of `dev`.
  testTestProfile = {
    expr = (opts {
      cargoProfile = "dev";
      runTests = true;
      profiles.test.opt-level = 1;
    }).dep;
    expected = [
      "-C opt-level=1"
      "-C debuginfo=2"
      "-C debug-assertions=on"
      "-C overflow-checks=on"
      "-C embed-bitcode=no"
    ];
  };

  # Other profiles are used for tests as they are.
  testReleaseTests = {
    expr = (opts { runTests = true; profiles.test.opt-level = 1; }).dep;
    expected = releaseOpts ++ noBitcode;
  };

  # `testCargoProfile` chooses the profile of the tests, "dev" meaning
  # "test" as for `cargoProfile`; the build keeps `cargoProfile`.
  testTestCargoProfile = {
    expr = lib.genAttrs [ "test" "dev" ] (testCargoProfile: {
      test = (opts { inherit testCargoProfile; runTests = true; profiles.test.opt-level = 1; }).dep;
      build = (opts { inherit testCargoProfile; profiles.test.opt-level = 1; }).dep;
    });
    expected = lib.genAttrs [ "test" "dev" ] (_: {
      test = [ "-C opt-level=1" "-C debuginfo=2" "-C debug-assertions=on" "-C overflow-checks=on" "-C embed-bitcode=no" ];
      build = releaseOpts ++ noBitcode;
    });
  };

  # `testCargoProfile` with the `cargoProfile` option, and a test build that
  # chooses its profile itself (`builtWith`'s `cargoProfile`).
  testTestCargoProfileWithCargoProfile = {
    expr =
      let
        depOpts = runTests: ((crate2nixWith { cargoProfile = "dev"; testCargoProfile = "release"; }).builtRustCratesWithFeatures {
          packageId = "pkg_root";
          features = [ "default" ];
          inherit buildRustCrateForPkgsFunc runTests;
        }).crates.pkg_dep.extraRustcOpts;
      in
      {
        test = depOpts true;
        build = depOpts false;
        override = (opts { testCargoProfile = "dev"; cargoProfile = "release"; runTests = true; }).dep;
      };
    expected = {
      test = releaseOpts ++ noBitcode;
      build = devOpts ++ noBitcode;
      override = releaseOpts ++ noBitcode;
    };
  };

  # The test graphs of several roots and of featureUnification = "workspace"
  # use `testCargoProfile`, too.
  testTestCargoProfileSharedGraphs = {
    expr =
      let
        forRoots = runTests: builtins.head ((crate2nixWith { testCargoProfile = "test"; }).builtRustCratesForRoots {
          packageIds = [ "pkg_root" ];
          features = [ "default" ];
          inherit buildRustCrateForPkgsFunc runTests;
        }).pkg_root.extraRustcOpts;
        workspace = crate2nixWith {
          featureUnification = "workspace";
          testCargoProfile = "test";
          buildRustCrateForPkgs = buildRustCrateForPkgsFunc;
        };
        forWorkspace = runTests: builtins.head (
          (workspace.builtRustCratesWithFeatures {
            packageId = "pkg_root";
            features = [ "default" ];
            inherit runTests;
          }).crates.pkg_dep.extraRustcOpts
        );
      in
      {
        rootsBuild = forRoots false;
        rootsTest = forRoots true;
        workspaceBuild = forWorkspace false;
        workspaceTest = forWorkspace true;
        workspaceShared = (workspace.builtRustCratesWithFeatures {
          packageId = "pkg_root";
          features = [ "default" ];
          runTests = true;
        }).crates.pkg_dep == workspace.workspaceBuiltRustCrates.test.crates.pkg_dep;
      };
    expected = {
      rootsBuild = "-C opt-level=3";
      rootsTest = "-C opt-level=0";
      workspaceBuild = "-C opt-level=3";
      workspaceTest = "-C opt-level=0";
      workspaceShared = true;
    };
  };

  # Without `applyCargoProfiles`, `testCargoProfile` applies the profiles to
  # the test builds only.
  testTestCargoProfileApplies = {
    expr = {
      test = profileAttrs (builtWith { applyCargoProfiles = null; testCargoProfile = "test"; runTests = true; }).dep;
      build = profileAttrs (builtWith { applyCargoProfiles = null; testCargoProfile = "test"; }).dep;
      notApplied = profileAttrs (builtWith { applyCargoProfiles = false; testCargoProfile = "test"; runTests = true; }).dep;
    };
    expected = {
      test = { release = false; codegenUnits = 16; extraRustcOpts = devOpts ++ noBitcode; extraRustcOptsForBuildRs = buildScript devOpts; };
      build = { release = true; codegenUnits = null; extraRustcOpts = [ ]; extraRustcOptsForBuildRs = null; };
      notApplied = { release = false; codegenUnits = null; extraRustcOpts = [ ]; extraRustcOptsForBuildRs = null; };
    };
  };

  testCustomProfile = {
    expr = profileAttrs (builtWith {
      cargoProfile = "small";
      profiles.small = {
        inherits = "release";
        opt-level = "z";
        debug = "line-tables-only";
        codegen-units = 1;
        split-debuginfo = "packed";
        rpath = true;
      };
    }).dep;
    expected = {
      release = true;
      codegenUnits = 1;
      extraRustcOpts = [
        "-C opt-level=z"
        "-C debuginfo=line-tables-only"
        "-C debug-assertions=off"
        "-C overflow-checks=off"
        "-C split-debuginfo=packed"
        "-C rpath"
        "-C embed-bitcode=no"
      ];
      extraRustcOptsForBuildRs = [
        "-C opt-level=z"
        "-C debuginfo=line-tables-only"
        "-C debug-assertions=off"
        "-C overflow-checks=off"
        "-C split-debuginfo=packed"
        "-C rpath"
        "-C codegen-units=1"
        "-C embed-bitcode=no"
      ];
    };
  };

  # A profile that inherits from `dev` sets `release = false`, which
  # `buildRustCrate` turns into `PROFILE=debug` for build scripts.
  testCustomDevProfile = {
    expr = (builtWith {
      cargoProfile = "dev-opt";
      profiles.dev-opt = { inherits = "dev"; opt-level = 1; };
    }).dep.release;
    expected = false;
  };

  testUnknownProfile = {
    expr = (builtins.tryEval (builtWith { cargoProfile = "nope"; }).dep.extraRustcOpts).success;
    expected = false;
  };

  # `package."*"` applies to all crates that are not workspace members,
  # `package.<name>` to the named crate.
  testPackageOverrides = {
    expr = lib.mapAttrs (_: c: builtins.head c.extraRustcOpts) (builtWith {
      profiles.release.package = {
        "*" = { opt-level = 2; };
        dep = { opt-level = 1; };
        "member_lib@1.0.0" = { opt-level = "s"; };
      };
    });
    expected = {
      root = "-C opt-level=3";
      member_lib = "-C opt-level=s";
      dep = "-C opt-level=1";
      pm = "-C opt-level=2";
      build_dep = "-C opt-level=2";
    };
  };

  # `rustflags` (cargo's unstable `profile-rustflags`) go where cargo puts
  # them, after `opt-level` and `debuginfo`. Lists of `package.<name>`,
  # `package."*"` and `build-override` replace the profile's, as in cargo,
  # with cargo's precedence: `package.<name>`, `package."*"`,
  # `build-override`, the profile.
  testRustflags = {
    expr = lib.mapAttrs (_: c: { inherit (c) extraRustcOpts extraRustcOptsForBuildRs; }) (builtWith {
      cargoProfileDefaults = false;
      profiles.release = {
        opt-level = 2;
        rustflags = [ "--cfg" "profile" ];
        package."*".rustflags = [ "--cfg" "star" ];
        package.member_lib.rustflags = [ ];
        build-override.rustflags = [ "--cfg" "build" ];
      };
    });
    expected =
      let
        withFlags = flags: [ "-C opt-level=2" ] ++ flags ++ releaseChecks;
        star = withFlags [ "--cfg" "star" ];
        none = withFlags [ ];
      in
      {
        root = { extraRustcOpts = withFlags [ "--cfg" "profile" ]; extraRustcOptsForBuildRs = withFlags [ "--cfg" "build" ]; };
        member_lib = { extraRustcOpts = none; extraRustcOptsForBuildRs = none; };
        dep = { extraRustcOpts = star; extraRustcOptsForBuildRs = star; };
        pm = { extraRustcOpts = star; extraRustcOptsForBuildRs = star; };
        build_dep = { extraRustcOpts = star; extraRustcOptsForBuildRs = star; };
      };
  };

  # The profile `rustflags` of `.cargo/config.toml` replace those of
  # Cargo.toml; `build.rustflags` come after the profile's flags, as with
  # cargo.
  testRustflagsFromDotCargoConfig = {
    expr = (builtWith {
      cargoProfileDefaults = false;
      profiles.release.rustflags = [ "--cfg" "cargo_toml" ];
      dotCargoConfig = {
        profile.release.rustflags = [ "--cfg" "config_profile" ];
        build.rustflags = [ "--cfg" "config_build" ];
      };
    }).root.extraRustcOpts;
    expected = [ "--cfg" "config_profile" ] ++ releaseChecks ++ [ "--cfg" "config_build" ];
  };

  # Like cargo, profile `rustflags` must be a list of strings.
  testRustflagsInvalid = {
    expr = map (rustflags: (builtins.tryEval (builtWith { profiles.release = { inherit rustflags; }; }).root.extraRustcOpts).success) [
      "--cfg x"
      [ 1 ]
      [ "--cfg" "x" ]
    ];
    expected = [ false false true ];
  };

  # `codegen-units` sets `codegenUnits`, which crate overrides can change.
  testPackageCodegenUnits = {
    expr = lib.mapAttrs (_: c: c.codegenUnits) (builtWith {
      profiles.release.package.dep.codegen-units = 4;
    });
    expected = { root = 16; dep = 4; pm = 16; build_dep = 16; member_lib = 16; };
  };

  # `build-override` applies to build scripts, proc-macros and build
  # dependencies, also when compiling natively with resolver "1", where these
  # crates otherwise share the derivations of the crates built for the target.
  testBuildOverride = {
    expr =
      let
        built = builtWith {
          resolverVersion = "1";
          profiles.release.build-override = { opt-level = 0; debug = 1; };
        };
      in
      {
        root = builtins.head built.root.extraRustcOpts;
        rootBuildScript = lib.take 2 built.root.extraRustcOptsForBuildRs;
        dep = builtins.head built.dep.extraRustcOpts;
        pm = lib.take 2 built.pm.extraRustcOpts;
        build_dep = lib.take 2 built.build_dep.extraRustcOpts;
      };
    expected = {
      root = "-C opt-level=3";
      rootBuildScript = [ "-C opt-level=0" "-C debuginfo=1" ];
      dep = "-C opt-level=3";
      pm = [ "-C opt-level=0" "-C debuginfo=1" ];
      build_dep = [ "-C opt-level=0" "-C debuginfo=1" ];
    };
  };

  # `package.<name>` wins over `build-override`.
  testPackageOverrideWinsOverBuildOverride = {
    expr = builtins.head (builtWith {
      profiles.release.build-override.opt-level = 0;
      profiles.release.package.pm.opt-level = 2;
    }).pm.extraRustcOpts;
    expected = "-C opt-level=2";
  };

  # Without `build-override` (and with resolver "1"), the crates built for
  # the build platform are those built for the target.
  testNoBuildOverrideSharesCrates = {
    expr =
      let
        crate2nix = crate2nixWith { resolverVersion = "1"; };
        graph = crate2nix.builtRustCratesGraph {
          crateConfigs = crates;
          inherit buildRustCrateForPkgsFunc;
          makeTarget = crate2nix.makeDefaultTarget;
          mergedFeatures = crate2nix.rootMergedFeatures {
            packageId = "pkg_root";
            features = [ "default" ];
            runTests = false;
          };
          withDevDependencies = _: false;
          profile = crate2nix.graphCargoProfile { name = "release"; runTests = false; };
        };
      in
      graph.build == graph;
    expected = true;
  };

  # `panic = "abort"` applies to the crates built for the target, not to
  # proc-macros, build dependencies and build scripts, nor to tests.
  testPanicAbort = {
    expr =
      let
        profiles.release.panic = "abort";
        hasAbort = opts: builtins.elem "-C panic=abort" opts;
        built = builtWith { inherit profiles; resolverVersion = "1"; };
        tests = builtWith { inherit profiles; runTests = true; };
      in
      {
        root = hasAbort built.root.extraRustcOpts;
        rootBuildScript = hasAbort built.root.extraRustcOptsForBuildRs;
        dep = hasAbort built.dep.extraRustcOpts;
        pm = hasAbort built.pm.extraRustcOpts;
        build_dep = hasAbort built.build_dep.extraRustcOpts;
        testRoot = hasAbort tests.root.extraRustcOpts;
        testDep = hasAbort tests.dep.extraRustcOpts;
      };
    expected = {
      root = true;
      rootBuildScript = false;
      dep = true;
      pm = false;
      build_dep = false;
      testRoot = false;
      testDep = false;
    };
  };

  # With LTO, the crates that link a final artifact get `-C lto`, the
  # libraries keep their bitcode.
  testLto = {
    expr = lib.mapAttrs (_: c: lib.subtractLists releaseOpts c.extraRustcOpts) (builtWith {
      profiles.release.lto = "thin";
    });
    expected = {
      root = [ "-C lto=thin" ];
      dep = [ ];
      pm = [ ];
      build_dep = [ ];
      member_lib = [ ];
    };
  };

  testLtoTrue = {
    expr = lib.subtractLists releaseOpts (builtWith { profiles.release.lto = true; }).root.extraRustcOpts;
    expected = [ "-C lto" ];
  };

  testLtoOff = {
    expr = lib.mapAttrs (_: c: lib.subtractLists releaseOpts c.extraRustcOpts) (builtWith {
      profiles.release.lto = "off";
    });
    expected = {
      root = [ "-C embed-bitcode=no" "-C lto=off" ];
      dep = [ "-C embed-bitcode=no" "-C lto=off" ];
      pm = [ "-C embed-bitcode=no" ];
      build_dep = [ "-C embed-bitcode=no" "-C lto=off" ];
      member_lib = [ "-C embed-bitcode=no" "-C lto=off" ];
    };
  };

  # The library that is tested is linked into a test executable.
  testLtoForTests = {
    expr = lib.mapAttrs (_: c: lib.subtractLists releaseOpts c.extraRustcOpts) (builtWith {
      profiles.release.lto = "fat";
      runTests = true;
    });
    expected = {
      root = [ "-C lto=fat" ];
      dep = [ ];
      pm = [ ];
      build_dep = [ ];
      member_lib = [ ];
    };
  };

  # rustc rejects `-C lto` when building an rlib together with a cdylib, and
  # for dylibs; a cdylib alone gets it.
  testLtoCrateTypes = {
    expr =
      let
        c2n = crate2nixWith { profiles.release.lto = true; };
        ltoOpts = crateConfig: lib.subtractLists releaseOpts
          (c2n.crateCargoProfileAttrs {
            profile = c2n.graphCargoProfile { name = "release"; runTests = false; };
            forHost = false;
            packageId = "pkg_x";
            inherit crateConfig;
            isTestRoot = false;
          }).extraRustcOpts;
      in
      map ltoOpts [
        (crate "x" { type = [ "cdylib" ]; })
        (crate "x" { type = [ "staticlib" ]; })
        (crate "x" { type = [ "lib" "cdylib" ]; })
        (crate "x" { type = [ "dylib" ]; crateBin = [{ name = "x"; }]; })
        (crate "x" { type = [ "rlib" ]; })
      ];
    expected = [ [ "-C lto" ] [ "-C lto" ] [ ] [ ] [ ] ];
  };

  # Like cargo, debug info isn't stripped if any crate has some.
  testStrip = {
    expr = map (args: builtins.elem "-C strip=debuginfo" (builtWith args).dep.extraRustcOpts) [
      { }
      { profiles.release.debug = 1; }
      { profiles.release.package.other.debug = true; }
      { profiles.release.build-override.debug = "limited"; }
      { profiles.release.package."*".debug = "none"; }
    ];
    expected = [ true false false false true ];
  };

  testExplicitStrip = {
    expr = map
      (strip: lib.filter (lib.hasPrefix "-C strip") (builtWith { profiles.release.strip = strip; }).dep.extraRustcOpts)
      [ true false "symbols" "none" ];
    expected = [ [ "-C strip=symbols" ] [ ] [ "-C strip=symbols" ] [ ] ];
  };

  # `cargoProfiles` is merged over the profiles from Cargo.toml one setting at
  # a time; new profiles need `inherits`.
  testCargoProfiles = {
    expr =
      let
        c2n = crate2nixWith {
          profiles.release.package.dep.opt-level = 1;
          cargoProfiles = {
            release.debug = 1;
            release.package.dep.codegen-units = 2;
            small = { inherits = "release"; opt-level = "z"; };
            smaller = { inherits = "small"; codegen-units = 1; };
          };
        };
      in
      {
        release = { inherit (c2n.resolvedCargoProfiles.release) debug package; };
        small = { inherit (c2n.resolvedCargoProfiles.small) debug opt-level inherits; };
        smaller = c2n.graphCargoProfile { name = "smaller"; runTests = false; };
      };
    expected = {
      release = { debug = 1; package.dep = { opt-level = 1; codegen-units = 2; }; };
      small = { debug = 1; opt-level = "z"; inherits = "release"; };
      smaller = {
        name = "smaller";
        apply = true;
        release = true;
        unwind = false;
        settings = builtinProfiles.release // {
          debug = 1;
          opt-level = "z";
          codegen-units = 1;
          inherits = "small";
          package.dep = { opt-level = 1; codegen-units = 2; };
        };
      };
    };
  };

  testCargoProfilesNeedInherits = {
    expr = (builtins.tryEval (crate2nixWith { cargoProfiles.new.opt-level = 1; }).resolvedCargoProfiles.new).success;
    expected = false;
  };

  # The profile can be chosen per build.
  testBuildRustCrateWithFeatures = {
    expr =
      let
        c2n = crate2nixWith { buildRustCrateForPkgs = buildRustCrateForPkgsFunc; };
        build = c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; };
      in
      [
        (builtins.head build.extraRustcOpts)
        (builtins.head (build.override { cargoProfile = "dev"; }).extraRustcOpts)
        (builtins.head (c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; cargoProfile = "dev"; }).extraRustcOpts)
      ];
    expected = [ "-C opt-level=3" "-C opt-level=0" "-C opt-level=0" ];
  };

  # The shared crates of `allWorkspaceMembers` use the profile, too, and get
  # a separate build-time graph for `build-override`.
  testBuiltRustCratesForRoots = {
    expr =
      let
        root = ((crate2nixWith {
          resolverVersion = "1";
          profiles.release.build-override.opt-level = 0;
        }).builtRustCratesForRoots {
          packageIds = [ "pkg_root" ];
          features = [ "default" ];
          inherit buildRustCrateForPkgsFunc;
          runTests = false;
        }).pkg_root;
      in
      {
        root = builtins.head root.extraRustcOpts;
        dep = builtins.head (builtins.elemAt root.dependencies 0).extraRustcOpts;
        pm = builtins.head (builtins.elemAt root.dependencies 1).extraRustcOpts;
      };
    expected = {
      root = "-C opt-level=3";
      dep = "-C opt-level=3";
      pm = "-C opt-level=0";
    };
  };

  # With featureUnification = "workspace", the shared crates use the default
  # profile.
  testWorkspaceUnification = {
    expr =
      let
        c2n = crate2nixWith {
          featureUnification = "workspace";
          cargoProfile = "dev";
          buildRustCrateForPkgs = buildRustCrateForPkgsFunc;
        };
      in
      [
        (builtins.head (c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; }).extraRustcOpts)
        (builtins.head (c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; cargoProfile = "release"; }).extraRustcOpts)
      ];
    expected = [ "-C opt-level=0" "-C opt-level=3" ];
  };

  # `inherits` of a profile from Cargo.toml can't be changed from Nix.
  testCargoProfilesKeepInherits = {
    expr = (crate2nixWith { cargoProfiles.test = { inherits = "release"; opt-level = 1; }; }).graphCargoProfile {
      name = "test";
      runTests = false;
    };
    expected = {
      name = "test";
      apply = true;
      release = false;
      unwind = false;
      settings = builtinProfiles.dev // { inherits = "dev"; opt-level = 1; };
    };
  };

  # The shared crates with featureUnification = "workspace" use a separate
  # graph for the crates built for the build platform with `panic = "abort"`.
  testWorkspaceUnificationPanicAbort = {
    expr =
      let
        c2n = crate2nixWith {
          featureUnification = "workspace";
          resolverVersion = "1";
          profiles.release.panic = "abort";
          buildRustCrateForPkgs = buildRustCrateForPkgsFunc;
        };
        root = c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; };
        hasAbort = c: builtins.elem "-C panic=abort" c.extraRustcOpts;
      in
      {
        root = hasAbort root;
        dep = hasAbort (builtins.elemAt root.dependencies 0);
        pm = hasAbort (builtins.elemAt root.dependencies 1);
        build_dep = hasAbort (builtins.head root.buildDependencies);
      };
    expected = { root = true; dep = true; pm = false; build_dep = false; };
  };

  # Likewise for the shared crates of `allWorkspaceMembers`.
  testBuiltRustCratesForRootsPanicAbort = {
    expr =
      let
        root = ((crate2nixWith {
          resolverVersion = "1";
          profiles.release.panic = "abort";
        }).builtRustCratesForRoots {
          packageIds = [ "pkg_root" ];
          features = [ "default" ];
          inherit buildRustCrateForPkgsFunc;
          runTests = false;
        }).pkg_root;
        hasAbort = c: builtins.elem "-C panic=abort" c.extraRustcOpts;
      in
      {
        root = hasAbort root;
        dep = hasAbort (builtins.elemAt root.dependencies 0);
        pm = hasAbort (builtins.elemAt root.dependencies 1);
        build_dep = hasAbort (builtins.head root.buildDependencies);
      };
    expected = { root = true; dep = true; pm = false; build_dep = false; };
  };

  # `applyCargoProfiles = null` (the default) without `cargoProfile`,
  # `cargoProfiles` or profile settings of `dotCargoConfig`: the crates are
  # built like before crate2nix supported profiles, whatever Cargo.toml says.
  testNotAppliedByDefault = {
    expr = lib.mapAttrs (_: profileAttrs) (builtWith {
      applyCargoProfiles = null;
      cargoProfileDefaults = true;
      profiles.release = { opt-level = "s"; codegen-units = 4; lto = true; panic = "abort"; };
    });
    expected = lib.genAttrs [ "root" "dep" "pm" "build_dep" "member_lib" ] (_: {
      release = true;
      codegenUnits = null;
      extraRustcOpts = [ ];
      extraRustcOptsForBuildRs = null;
    });
  };

  # `release` still selects what `buildRustCrate` gets.
  testNotAppliedReleaseFalse = {
    expr = profileAttrs (builtWith { applyCargoProfiles = null; release = false; }).dep;
    expected = { release = false; codegenUnits = null; extraRustcOpts = [ ]; extraRustcOptsForBuildRs = null; };
  };

  # Without profiles, crates built for the build platform share the
  # derivations of those built for the target (resolver "1"), as before.
  testNotAppliedSharesCrates = {
    expr =
      let
        c2n = crate2nixWith {
          applyCargoProfiles = null;
          resolverVersion = "1";
          profiles.release = { panic = "abort"; build-override.opt-level = 0; };
        };
        graph = c2n.builtRustCratesGraph {
          crateConfigs = crates;
          inherit buildRustCrateForPkgsFunc;
          makeTarget = c2n.makeDefaultTarget;
          mergedFeatures = c2n.rootMergedFeatures {
            packageId = "pkg_root";
            features = [ "default" ];
            runTests = false;
          };
          withDevDependencies = _: false;
          profile = c2n.graphCargoProfile { name = "release"; runTests = false; };
        };
      in
      graph.build == graph;
    expected = true;
  };

  # `applyCargoProfiles = false` turns them off also with `cargoProfile`,
  # which then only selects `release`.
  testApplyCargoProfilesFalse = {
    expr = profileAttrs (builtWith {
      applyCargoProfiles = false;
      cargoProfile = "dev";
      cargoProfiles.dev.opt-level = 1;
    }).dep;
    expected = { release = false; codegenUnits = null; extraRustcOpts = [ ]; extraRustcOptsForBuildRs = null; };
  };

  # Each of these asks for the profiles with `applyCargoProfiles = null`.
  testAppliedWhenAskedFor =
    let
      optLevel = args: lib.findFirst (_: true) null
        ((crate2nixWith ({
          applyCargoProfiles = null;
          cargoProfileDefaults = false;
          profiles.release.opt-level = "s";
          profiles.dev.opt-level = 1;
        } // args)).builtRustCratesWithFeatures {
          packageId = "pkg_root";
          features = [ "default" ];
          inherit buildRustCrateForPkgsFunc;
          runTests = false;
        }).crates.pkg_dep.extraRustcOpts;
    in
    {
      expr = map optLevel [
        { }
        { cargoProfile = "release"; }
        { cargoProfiles.release.debug = 1; }
        { dotCargoConfig.profile.release.debug = 1; }
        { dotCargoConfig.build.rustflags = [ ]; }
      ];
      expected = [ null "-C opt-level=s" "-C opt-level=s" "-C opt-level=s" null ];
    };

  # Choosing the profile per build applies it to that build only.
  testAppliedByOverride = {
    expr =
      let
        c2n = crate2nixWith {
          applyCargoProfiles = null;
          cargoProfileDefaults = false;
          profiles.dev.opt-level = 1;
          buildRustCrateForPkgs = buildRustCrateForPkgsFunc;
        };
        build = c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; };
      in
      [
        build.extraRustcOpts
        (build.override { cargoProfile = "dev"; }).extraRustcOpts
        (build.override { cargoProfile = "dev"; }).release
      ];
    expected = [ [ ] ([ "-C opt-level=1" ] ++ devChecks) false ];
  };

  # Likewise with featureUnification = "workspace": the build that chooses
  # its profile doesn't share the crates built without profiles.
  testAppliedByOverrideWorkspaceUnification = {
    expr =
      let
        c2n = crate2nixWith {
          applyCargoProfiles = null;
          cargoProfileDefaults = false;
          featureUnification = "workspace";
          profiles.release.opt-level = "s";
          buildRustCrateForPkgs = buildRustCrateForPkgsFunc;
        };
      in
      [
        (c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; }).extraRustcOpts
        (c2n.buildRustCrateWithFeatures { packageId = "pkg_root"; cargoProfile = "release"; }).extraRustcOpts
      ];
    expected = [ [ ] ([ "-C opt-level=s" ] ++ releaseChecks) ];
  };

  # `cargoProfileDefaults = false`: only the settings of the profile turn into
  # flags, `buildRustCrate`'s defaults apply to the others. Except
  # `debug-assertions` and `overflow-checks`, which rustc would otherwise
  # derive from `opt-level`.
  testOnlyExplicitSettings = {
    expr = lib.mapAttrs (_: profileAttrs) (builtWith {
      cargoProfileDefaults = false;
      profiles.release = {
        opt-level = "s";
        codegen-units = 4;
        debug-assertions = true;
        lto = "thin";
        build-override.opt-level = 0;
      };
    });
    expected =
      let
        build = {
          release = true;
          codegenUnits = 4;
          extraRustcOpts = [ "-C opt-level=0" "-C debug-assertions=on" "-C overflow-checks=off" ];
          extraRustcOptsForBuildRs = [ "-C opt-level=0" "-C debug-assertions=on" "-C overflow-checks=off" "-C codegen-units=4" ];
        };
        target = build // { extraRustcOpts = [ "-C opt-level=s" "-C debug-assertions=on" "-C overflow-checks=off" ]; };
      in
      {
        root = target // { extraRustcOpts = target.extraRustcOpts ++ [ "-C lto=thin" ]; };
        dep = target;
        member_lib = target;
        pm = build;
        build_dep = build;
      };
  };

  # A profile without settings gives no codegen units, and only the debug
  # assertions and overflow checks of `dev` or `release`.
  testOnlyExplicitSettingsEmpty = {
    expr = map (args: profileAttrs (builtWith ({ cargoProfileDefaults = false; } // args)).root) [
      { }
      { release = false; }
    ];
    expected = [
      { release = true; codegenUnits = null; extraRustcOpts = releaseChecks; extraRustcOptsForBuildRs = releaseChecks; }
      { release = false; codegenUnits = null; extraRustcOpts = devChecks; extraRustcOptsForBuildRs = devChecks; }
    ];
  };

  # `opt-level` doesn't change the debug assertions and overflow checks of
  # the profile, as rustc would derive them from it; the profile's own
  # settings win.
  testOptLevelKeepsChecks = {
    expr = map (args: (opts ({ cargoProfileDefaults = false; } // args)).dep) [
      { cargoProfile = "dev"; profiles.dev.opt-level = 1; }
      { profiles.release.opt-level = 0; }
      { cargoProfile = "dev"; profiles.dev.package."*".opt-level = 3; }
      { profiles.release = { opt-level = 0; overflow-checks = true; }; }
    ];
    expected = [
      ([ "-C opt-level=1" ] ++ devChecks)
      ([ "-C opt-level=0" ] ++ releaseChecks)
      ([ "-C opt-level=3" ] ++ devChecks)
      [ "-C opt-level=0" "-C debug-assertions=off" "-C overflow-checks=on" ]
    ];
  };

  # When profiles don't apply, `extraRustcOptsForBuildRs` isn't passed, so
  # that the derivations are the same as without profile support.
  testNotAppliedNoBuildRsOpts = {
    expr =
      let
        c2n = crate2nixWith { applyCargoProfiles = null; };
        root = (c2n.builtRustCratesWithFeatures {
          packageId = "pkg_root";
          features = [ "default" ];
          inherit buildRustCrateForPkgsFunc;
          runTests = false;
        }).crates.pkg_root;
      in
      map (c: c ? extraRustcOptsForBuildRs || c ? codegenUnits) [ root (builtins.head root.dependencies) ];
    expected = [ false false ];
  };

  # An unknown profile is an error that lists the known ones, also when
  # profiles don't apply.
  testUnknownProfileNotApplied = {
    expr = (builtins.tryEval ((crate2nixWith { applyCargoProfiles = false; }).graphCargoProfile {
      name = "nope";
      runTests = false;
    }).release).success;
    expected = false;
  };

  # Invalid values of the new arguments are errors.
  testInvalidArguments = {
    expr = map
      (args: (builtins.tryEval ((crate2nixWith args).cargoProfilesApply true)).success)
      [{ applyCargoProfiles = "yes"; } { cargoProfileDefaults = null; } { }];
    expected = [ false false true ];
  };

  # Without cargo's defaults, nothing is stripped unless `strip` is set, and
  # no LTO setting gives `-C embed-bitcode=no`, so that `-C lto` from a crate
  # override still works.
  testOnlyExplicitSettingsStripAndBitcode = {
    expr = map (profile: (builtWith { cargoProfileDefaults = false; profiles.release = profile; }).dep.extraRustcOpts) [
      { debug = false; }
      { debug = false; strip = "symbols"; }
      { lto = false; }
      { lto = "off"; }
      { lto = true; }
    ];
    expected = [
      ([ "-C debuginfo=0" ] ++ releaseChecks)
      ([ "-C debuginfo=0" ] ++ releaseChecks ++ [ "-C strip=symbols" ])
      releaseChecks
      (releaseChecks ++ [ "-C lto=off" ])
      releaseChecks
    ];
  };

  # `cargoProfileDefaults` also applies to profiles chosen with `cargoProfile`
  # and to tests: `test` is derived from `dev`.
  testDefaultsForTests = {
    expr = map (cargoProfileDefaults: (opts { inherit cargoProfileDefaults; cargoProfile = "dev"; runTests = true; }).dep) [ false true ];
    expected = [ devChecks (devOpts ++ noBitcode) ];
  };

  # Settings that crate2nix doesn't apply give a warning (#581), also in
  # `build-override` and `package` sections, where `lto` and `panic` don't
  # apply. `incremental` doesn't: Nix builds are never incremental.
  testIgnoredSettingsWarnings = {
    expr = (crate2nixWith { }).ignoredCargoProfileSettingsWarnings "release" {
      opt-level = 3;
      incremental = true;
      trim-paths = true;
      rustflags = [ "-Zfoo" ];
      build-override = { opt-level = 0; trim-paths = "all"; };
      package."*" = { debug = 1; lto = true; };
      package.dep = { codegen-units = 4; panic = "abort"; };
    };
    expected = map (setting: "crate2nix: cargo profile setting profile.release.${setting} is not applied by crate2nix, ignored.") [
      "trim-paths"
      "build-override.trim-paths"
      "package.\"*\".lto"
      "package.\"dep\".panic"
    ];
  };

  # Cargo's built-in profiles and settings give no warnings.
  testNoWarningsForBuiltinProfiles = {
    expr =
      let c2n = crate2nixWith { profiles = lib.mapAttrs (_: s: s) builtinProfiles; };
      in lib.mapAttrs c2n.ignoredCargoProfileSettingsWarnings c2n.resolvedCargoProfiles;
    expected = lib.mapAttrs (_: _: [ ]) noProfiles;
  };

  # The warnings are for the resolved profiles, with the settings of
  # Cargo.toml, .cargo/config.toml and `cargoProfiles`, and inherited ones.
  testIgnoredSettingsFromAllSources = {
    expr =
      let
        c2n = crate2nixWith {
          profiles.release.trim-paths = true;
          dotCargoConfig.profile.release.foo = 1;
          cargoProfiles.small = { inherits = "release"; bar = 2; };
        };
      in
      map (lib.removePrefix "crate2nix: cargo profile setting ")
        (c2n.ignoredCargoProfileSettingsWarnings "small" c2n.resolvedCargoProfiles.small);
    expected = map (setting: "profile.small.${setting} is not applied by crate2nix, ignored.") [ "bar" "foo" "trim-paths" ];
  };

  # Ignored settings don't change the flags, and don't break the build.
  testIgnoredSettingsDontChangeFlags = {
    expr = opts { profiles.release = { trim-paths = true; package.dep.foo = 1; }; };
    expected = opts { };
  };

  # The settings in `cargoProfileCrateKeys` are the ones that crate2nix
  # applies per crate: each changes the flags of the crate it is set for,
  # in `build-override` (and then the build-time crates get their own graph)
  # and in `package` sections. A sample value for each listed setting, which
  # differs from the release defaults.
  testCrateKeysChangeFlags =
    let
      samples = {
        opt-level = 1;
        debug = 2;
        strip = "symbols";
        split-debuginfo = "packed";
        debug-assertions = true;
        overflow-checks = true;
        codegen-units = 7;
        rpath = true;
        rustflags = [ "-Zfoo" ];
      };
      keys = (crate2nixWith { }).cargoProfileCrateKeys;
      separateHost = profiles:
        let c2n = crate2nixWith { inherit profiles; };
        in c2n.separateHostCargoProfile (c2n.graphCargoProfile { name = "release"; runTests = false; });
      unchanged = builtWith { };
      changes = key:
        let
          inBuildOverride = builtWith { profiles.release.build-override.${key} = samples.${key}; };
          inPackage = builtWith { profiles.release.package.dep.${key} = samples.${key}; };
        in
        {
          buildOverride = profileAttrs inBuildOverride.build_dep != profileAttrs unchanged.build_dep;
          separateHost = separateHost { release.build-override.${key} = samples.${key}; };
          package = profileAttrs inPackage.dep != profileAttrs unchanged.dep;
        };
    in
    {
      # A setting added to `cargoProfileCrateKeys` needs a sample here.
      expr = {
        keys = lib.sort lib.lessThan keys;
        changes = lib.genAttrs keys changes;
      };
      expected = {
        keys = builtins.attrNames samples;
        changes = lib.genAttrs keys (_: { buildOverride = true; separateHost = true; package = true; });
      };
    };

  # Settings that crate2nix ignores in `build-override` (with a warning, or
  # `incremental` without) don't give the build-time crates their own graph,
  # and they don't change any flags: the derivations stay the same.
  testIgnoredBuildOverrideKeysShareGraph =
    let
      buildOverride = { trim-paths = true; incremental = false; lto = true; panic = "abort"; foo = 1; };
      c2n = crate2nixWith { profiles.release.build-override = buildOverride; };
    in
    {
      expr = {
        separateHost = c2n.separateHostCargoProfile (c2n.graphCargoProfile { name = "release"; runTests = false; });
        attrs = lib.mapAttrs (_: profileAttrs) (builtWith { profiles.release.build-override = buildOverride; });
      };
      expected = {
        separateHost = false;
        attrs = lib.mapAttrs (_: profileAttrs) (builtWith { });
      };
    };

  # Only the applied settings reach the code that turns them into flags:
  # the settings of the profile, also in its `build-override` and `package`
  # sections, and the settings of each crate.
  testProfileSettingsOnlyApplied =
    let
      c2n = crate2nixWith {
        profiles.release = {
          trim-paths = true;
          incremental = false;
          build-override = { opt-level = 0; trim-paths = true; lto = true; };
          package."*" = { debug = 1; foo = 1; };
          package.dep = { codegen-units = 4; panic = "abort"; };
        };
      };
      profile = c2n.graphCargoProfile { name = "release"; runTests = false; };
      crateKeys = forHost: packageId: builtins.attrNames (c2n.crateCargoProfileSettings {
        inherit profile forHost packageId;
        crateConfig = crates.${packageId};
      });
    in
    {
      expr = {
        profile = builtins.attrNames profile.settings;
        build-override = profile.settings.build-override;
        package = profile.settings.package;
        dep = crateKeys true "pkg_dep";
        root = crateKeys false "pkg_root";
      };
      expected = {
        profile = lib.sort lib.lessThan (builtins.attrNames builtinProfiles.release ++ [ "build-override" "package" ]);
        build-override = { opt-level = 0; };
        package = { "*" = { debug = 1; }; dep = { codegen-units = 4; }; };
        dep = [ "codegen-units" "debug" "debug-assertions" "opt-level" "overflow-checks" "rpath" ];
        root = [ "debug" "debug-assertions" "opt-level" "overflow-checks" "rpath" ];
      };
    };
}
