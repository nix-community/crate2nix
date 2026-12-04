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
  builtinProfiles = (pkgs.callPackage ../default.nix { }).resolvedCargoProfiles;
  # The template functions as included in a Cargo.nix with these crates and
  # the profiles from Cargo.toml `profiles` (merged over the built-in ones,
  # as `crate2nix generate` does), called with `args`.
  crate2nixWith = { profiles ? { }, ... }@args: pkgs.callPackage ../default.nix ({
    inherit crates;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "pkg_root" "pkg_member_lib" ];
    profilesFromCargoToml = lib.recursiveUpdate builtinProfiles profiles;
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
  profileAttrs = c: { inherit (c) release codegenUnits extraRustcOpts extraRustcOptsForBuildRs; };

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

  # The `cargoProfile` argument of Cargo.nix.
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

  testCustomProfile = {
    expr = profileAttrs (builtWith {
      cargoProfile = "small";
      profiles.small = builtinProfiles.release // {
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
      profiles.dev-opt = builtinProfiles.dev // { inherits = "dev"; opt-level = 1; };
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
        release = { inherit (c2n.resolvedCargoProfiles.release) debug opt-level package; };
        small = { inherit (c2n.resolvedCargoProfiles.small) debug opt-level inherits; };
        smaller = c2n.graphCargoProfile { name = "smaller"; runTests = false; };
      };
    expected = {
      release = { debug = 1; opt-level = 3; package.dep = { opt-level = 1; codegen-units = 2; }; };
      small = { debug = 1; opt-level = "z"; inherits = "release"; };
      smaller = {
        name = "smaller";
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
      release = false;
      unwind = false;
      settings = builtinProfiles.test // { opt-level = 1; };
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
}
