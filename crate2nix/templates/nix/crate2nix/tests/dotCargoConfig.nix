{ lib, pkgs, crate2nix }:
let
  dotCargoConfigLib = import ../cargo-config.nix { inherit lib; };
  fixtures = ./dotCargoConfig;

  target = crate2nix.makeDefaultTarget (lib.systems.elaborate "x86_64-linux");
  matches = cfg: dotCargoConfigLib.evalCfg { inherit target; targetFeatures = [ "sse2" ]; } (dotCargoConfigLib.parseCfg cfg);

  rustflagsOf = settings: dotCargoConfigLib.rustflags {
    inherit settings;
    triple = "x86_64-unknown-linux-gnu";
    matchesCfg = matches;
  };

  resolve = dotCargoConfig: dirs: dotCargoConfigLib.resolve { inherit dotCargoConfig dirs; };

  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  crates = {
    "pkg_root" = crate "root" {
      dependencies = [
        { name = "dep"; packageId = "pkg_dep"; }
        { name = "pm"; packageId = "pkg_pm"; }
      ];
      buildDependencies = [
        { name = "build_dep"; packageId = "pkg_build_dep"; }
      ];
    };
    "pkg_dep" = crate "dep" { };
    "pkg_pm" = crate "pm" { procMacro = true; };
    "pkg_build_dep" = crate "build_dep" { };
  };
  # A package set that cross-compiles from this platform.
  pkgsCross = pkgs.pkgsCross.${if pkgs.stdenv.hostPlatform.isAarch64 then "gnu64" else "aarch64-multiplatform"};
  # The `buildRustCrate` arguments of the crates, built with `pkgs'` and the
  # template arguments `args`.
  builtWith =
    { pkgs' ? pkgs, ... }@args:
    let
      root = ((pkgs'.callPackage ../default.nix ({
        inherit crates;
        rootFeatures = [ "default" ];
        workspaceMemberIds = [ "pkg_root" ];
      } // builtins.removeAttrs args [ "pkgs'" ])).builtRustCratesWithFeatures {
        packageId = "pkg_root";
        features = [ "default" ];
        buildRustCrateForPkgsFunc = _: crateConfig: crateConfig;
        runTests = false;
      }).crates.pkg_root;
      named = name: lib.findFirst (d: d.crateName == name) (throw "no ${name}");
    in
    {
      inherit root;
      dep = named "dep" root.dependencies;
      pm = named "pm" root.dependencies;
      build_dep = named "build_dep" root.buildDependencies;
    };
  flagsOf = crate: {
    extraRustcOpts = crate.extraRustcOpts;
    extraRustcOptsForBuildRs = crate.extraRustcOptsForBuildRs or [ ];
  };
  # The flags that `args` add to those of the cargo profile, which come
  # first.
  addedFlags =
    args:
    let
      base = builtWith { pkgs' = args.pkgs' or pkgs; };
    in
    lib.mapAttrs
      (name: crate: lib.mapAttrs
        (attr: flags:
        let profileFlags = (flagsOf base.${name}).${attr}; in
        assert lib.take (builtins.length profileFlags) flags == profileFlags;
        lib.drop (builtins.length profileFlags) flags)
        (flagsOf crate))
      (builtWith args);
  settings = {
    build.rustflags = [ "--cfg" "build" ];
    target."cfg(unix)".rustflags = [ "--cfg" "unix" ];
    target."cfg(windows)".rustflags = [ "--cfg" "windows" ];
  };
in
{
  testParseCfg = {
    expr = map dotCargoConfigLib.parseCfg [
      "cfg(unix)"
      ''cfg(target_os = "linux")''
      ''cfg( all ( unix , not(target_arch="x86"), any(), ) )''
      "cfg(true)"
    ];
    expected = [
      { name = "unix"; }
      { key = "target_os"; value = "linux"; }
      { all = [{ name = "unix"; } { not = { key = "target_arch"; value = "x86"; }; } { any = [ ]; }]; }
      { literal = true; }
    ];
  };

  testParseCfgErrors = {
    expr = map (cfg: (builtins.tryEval (dotCargoConfigLib.parseCfg cfg)).success) [
      "cfg(unix"
      "cfg(unix windows)"
      ''cfg(target_os = linux)''
      "cfg(not(unix, windows))"
      "cfg(un-ix)"
      "unix"
    ];
    expected = [ false false false false false false ];
  };

  # The same as the `cfg(...)` of dependencies.
  testEvalCfg = {
    expr = map matches [
      "cfg(unix)"
      "cfg(windows)"
      ''cfg(target_os = "linux")''
      ''cfg(target_arch = "x86_64")''
      ''cfg(target_family = "unix")''
      ''cfg(target_env = "gnu")''
      ''cfg(target_pointer_width = "64")''
      ''cfg(target_has_atomic = "64")''
      "cfg(target_has_atomic)"
      ''cfg(target_feature = "sse2")''
      ''cfg(feature = "std")''
      ''cfg(all(unix, not(windows), any(target_os = "macos", target_os = "linux")))''
      "cfg(all())"
      "cfg(any())"
      "cfg(false)"
    ];
    expected = [ true false true true true true true true false true false true true false false ];
  };

  testMergeSettings = {
    expr = dotCargoConfigLib.mergeSettings
      { build = { rustflags = [ "a" ]; jobs = 1; }; env.A = "outer"; }
      { build = { rustflags = [ "b" ]; jobs = 2; }; env.A = { value = "inner"; }; env.B = "b"; };
    expected = { build = { rustflags = [ "a" "b" ]; jobs = 2; }; env = { A = { value = "inner"; }; B = "b"; }; };
  };

  # Matching target.<triple> and target.'cfg(...)' rustflags are used
  # instead of build.rustflags.
  testTargetRustflags = {
    expr = rustflagsOf (settings // {
      target = settings.target // { x86_64-unknown-linux-gnu.rustflags = [ "--cfg" "triple" ]; };
    });
    expected = [ "--cfg" "triple" "--cfg" "unix" ];
  };

  testCfgRustflagsInKeyOrder = {
    expr = rustflagsOf {
      target."cfg(unix)".rustflags = [ "unix" ];
      target."cfg(all())".rustflags = [ "all" ];
    };
    expected = [ "all" "unix" ];
  };

  testBuildRustflagsWithoutMatchingTarget = {
    expr = rustflagsOf (builtins.removeAttrs settings [ "target" ] // {
      target."cfg(windows)".rustflags = [ "--cfg" "windows" ];
      target.aarch64-unknown-linux-gnu.rustflags = [ "--cfg" "aarch64" ];
    });
    expected = [ "--cfg" "build" ];
  };

  testRustflagsString = {
    expr = rustflagsOf { build.rustflags = "  -C target-cpu=native\t--cfg  x "; };
    expected = [ "-C" "target-cpu=native" "--cfg" "x" ];
  };

  testRustflagsInvalid = {
    expr = (builtins.tryEval (rustflagsOf { build.rustflags = [ 1 ]; })).success;
    expected = false;
  };

  testEscapeRustflag = {
    expr = map dotCargoConfigLib.escapeRustflag [ "-Cdebuginfo=1" ''feature="x"'' "a$b\\`" ];
    expected = [ "-Cdebuginfo=1" ''feature=\"x\"'' "a\\$b\\\\\\`" ];
  };

  testEscapeRustflagUnsupported = {
    expr = map (flag: (builtins.tryEval (dotCargoConfigLib.escapeRustflag flag)).success) [
      "a b"
      "a'b"
      "--check-cfg=cfg(tokio_unstable)"
      "a;b"
      "a*"
      "~"
      "#x"
      "a\nb"
      "-Clink-arg=-Wl,-z,relro"
    ];
    expected = [ false false false false false false false false true ];
  };

  testMayHaveAppliedSettings = {
    expr = map (dotCargoConfigLib.mayHaveAppliedSettings { }) [
      "[build]\nrustflags = []"
      "[target.x]\nrustflags = \"x\""
      "[ env ]\nA = \"b\""
      "env.A = \"b\""
      "  env = { A = \"b\" }"
      "[alias]\nb = \"build\""
      "[environment]\nx = 1"
      "# not valid TOML: but not parsed [["
    ];
    expected = [ true true true true true false false false ];
  };

  # `dotCargoConfig = null` does not parse the files: an invalid one still
  # only gives the warning.
  testResolveNullDoesNotParse = {
    expr = builtins.length (resolve null [ (fixtures + "/invalid") ]).warnings;
    expected = 1;
  };

  testInvalidTables = {
    expr = map (settings: (builtins.tryEval (rustflagsOf settings)).success) [
      { target = "x"; }
      { build = "x"; }
    ];
    expected = [ false false ];
  };

  testEnv = {
    expr = dotCargoConfigLib.env {
      env = {
        PLAIN = "plain";
        FORCED = { value = "forced"; force = true; };
        TABLE = { value = "table"; };
        RELATIVE = { value = "rel"; relative = true; };
        NOT_RELATIVE = { value = "abs"; relative = false; };
        "INVALID-NAME" = "x";
        NO_VALUE = { force = true; };
        FORCE_NOT_BOOL = { value = "x"; force = "yes"; };
      };
    };
    expected = {
      vars = {
        PLAIN = { value = "plain"; force = false; };
        FORCED = { value = "forced"; force = true; };
        TABLE = { value = "table"; force = false; };
        NOT_RELATIVE = { value = "abs"; force = false; };
        FORCE_NOT_BOOL = { value = "x"; force = false; };
      };
      warnings = [
        "[env] INVALID-NAME: not a valid name for an environment variable, skipped."
        "[env] NO_VALUE: expected a string or a table with a string `value`, skipped."
        "[env] RELATIVE: `relative = true` is not supported by crate2nix, skipped."
      ];
    };
  };

  testEnvHookScript = {
    expr = dotCargoConfigLib.envHookScript {
      A = { value = "it's"; force = false; };
      B = { value = "b"; force = true; };
    };
    expected = ''
      crate2nixSetCargoConfigEnv() {
        if [ -z "''${A+x}" ]; then export A='it'\'''s'; fi
        export B=${lib.escapeShellArg "b"}
      }
      preConfigureHooks+=(crate2nixSetCargoConfigEnv)
    '';
  };

  # Innermost first; the legacy `.cargo/config` wins over `config.toml`.
  testReadConfigFiles = {
    expr = map (file: file.settings.build.rustflags) (dotCargoConfigLib.readConfigFiles [
      (fixtures + "/outer/legacy")
      (fixtures + "/outer/inner")
      (fixtures + "/outer")
      fixtures
    ]);
    expected = [ [ "--cfg" "outer" ] [ "--cfg" "inner" ] "--cfg legacy" ];
  };

  # Only the directories in the same store path as the first one.
  testSourceDirs = {
    expr = {
      store = dotCargoConfigLib.sourceDirs [
        "${builtins.storeDir}/00000000000000000000000000000000-source/ws"
        "${builtins.storeDir}/00000000000000000000000000000000-source"
        builtins.storeDir
        "/"
      ];
      notStore = dotCargoConfigLib.sourceDirs [ "/src/ws" "/src" "/" ];
    };
    expected = {
      store = [
        "${builtins.storeDir}/00000000000000000000000000000000-source/ws"
        "${builtins.storeDir}/00000000000000000000000000000000-source"
      ];
      notStore = [ "/src/ws" "/src" "/" ];
    };
  };

  # A store copy that contains the workspace and its parent: the parent's
  # file is read, the store directory and the directories above it are not
  # (Nix refuses to look up `/nix/store/.cargo`).
  testReadConfigFilesStoreCopy = {
    expr =
      let
        copy = builtins.path { path = fixtures + "/outer"; name = "source"; };
      in
      map (file: file.settings.build.rustflags) (dotCargoConfigLib.readConfigFiles (import "${copy}/inner/dirs.nix"));
    expected = [ [ "--cfg" "outer" ] [ "--cfg" "inner" ] ];
  };

  # `Cargo.nix` generated where the git root was further up (e.g. in a
  # monorepo), used from a store copy of only the workspace's directory:
  # all listed parents are outside the source. The default `null` reads the
  # file in the workspace root for its warning.
  testResolveNullStoreCopyOfWorkspaceOnly = {
    expr =
      let
        copy = builtins.path { path = fixtures + "/outer/inner"; name = "source"; };
      in
      builtins.length (resolve null (import "${copy}/dirs.nix")).warnings;
    expected = 1;
  };

  testResolveTrue = {
    expr =
      let
        resolved = resolve true [ (fixtures + "/outer/inner") (fixtures + "/outer") ];
      in
      {
        inherit (resolved) warnings;
        rustflags = rustflagsOf resolved.settings;
        inherit (resolved.env) vars;
      };
    expected = {
      warnings = [ ];
      rustflags = [ "--cfg" "outer" "--cfg" "inner" ];
      vars = {
        OUTER = { value = "outer"; force = false; };
        SHARED = { value = "from-inner"; force = true; };
      };
    };
  };

  # An attribute set is applied instead of the files.
  testResolveAttrs = {
    expr = (resolve { build.rustflags = [ "x" ]; } [ (fixtures + "/outer") ]).settings;
    expected = { build.rustflags = [ "x" ]; };
  };

  testResolveNullWarns = {
    expr =
      let
        resolved = resolve null [ (fixtures + "/outer") ];
      in
      {
        inherit (resolved) settings;
        vars = resolved.env.vars;
        warnings = map (lib.hasInfix "may have settings that crate2nix can apply (rustflags, [env]), but they are not applied") resolved.warnings;
      };
    expected = { settings = { }; vars = { }; warnings = [ true ]; };
  };

  # Only settings that crate2nix would apply cause the warning.
  testResolveNullWithoutAppliedSettings = {
    expr = (resolve null [ (fixtures + "/unrelated") ]).warnings;
    expected = [ ];
  };

  # Without opting in, the parents are not even looked at.
  testResolveNullDoesNotReadParents = {
    expr = (resolve null [ (fixtures + "/unrelated") (throw "parent must not be read") ]).warnings;
    expected = [ ];
  };

  testResolveNullWithoutDirs = {
    expr = (resolve null [ ]).warnings;
    expected = [ ];
  };

  # Without opting in, only the workspace root is read: a config file in a
  # parent directory gives no warning (the same file in the root does, see
  # testResolveNullWarns). `true` still reads and applies the parents.
  testResolveNullReadsOnlyTheRoot = {
    expr =
      let
        inParent = import (fixtures + "/outer/no-config/dirs.nix");
        both = import (fixtures + "/outer/inner/dirs.nix");
        warnsAbout = dir: lib.hasInfix "${dir}/.cargo/config.toml";
      in
      {
        parent = (resolve null inParent).warnings;
        # Root and parent both have one: only the root's is named.
        both = map
          (warning: { inner = warnsAbout "/outer/inner" warning; outer = warnsAbout "/outer" warning; })
          (resolve null both).warnings;
        trueReadsParent = rustflagsOf (resolve true inParent).settings;
      };
    expected = {
      parent = [ ];
      both = [{ inner = true; outer = false; }];
      trueReadsParent = [ "--cfg" "outer" ];
    };
  };

  testResolveFalse = {
    expr = resolve false [ (fixtures + "/outer") ];
    expected = { settings = { }; env = { vars = { }; warnings = [ ]; }; warnings = [ ]; };
  };

  testResolveInvalid = {
    expr = (builtins.tryEval (resolve "yes" [ ]).settings).success;
    expected = false;
  };

  testIgnoredSettingsWarnings = {
    expr = (resolve
      {
        alias.b = "build";
        build = { target = "x"; jobs = 4; rustdocflags = [ ]; };
        profile.release.lto = true;
        target.x86_64-unknown-linux-gnu = {
          linker = "cc";
          rustflags = [ ];
          rustdocflags = [ ];
          foo.rustc-link-lib = [ "foo" ];
        };
        target."cfg(unix)".runner = "x";
        unstable.build-std = [ "std" ];
      } [ ]).warnings;
    expected = map (warning: "crate2nix: .cargo/config.toml: " + warning) [
      "build.target has no effect: use nixpkgs' cross-compilation (crossSystem, pkgsCross) instead."
      "build.jobs has no effect on crate2nix builds."
      "[alias] has no effect on crate2nix builds."
      "build.rustdocflags is not applied by crate2nix."
      "[profile.*] is not applied by crate2nix here."
      "target.'cfg(unix)'.runner has no effect: the linker and runner come from the stdenv."
      "target.x86_64-unknown-linux-gnu.foo: overrides of build scripts have no effect, use crate overrides instead."
      "target.x86_64-unknown-linux-gnu.linker has no effect: the linker and runner come from the stdenv."
      "target.x86_64-unknown-linux-gnu.rustdocflags is not applied by crate2nix."
    ];
  };

  # Without dotCargoConfig, nothing changes.
  testNotAppliedByDefault = {
    expr = lib.mapAttrs (_: flagsOf) (builtWith { dotCargoConfig = null; })
      == lib.mapAttrs (_: flagsOf) (builtWith { dotCargoConfig = false; });
    expected = true;
  };

  # Without cross-compilation, the rustflags apply to all crates and build
  # scripts, before targetFeatures and the crate config.
  testNativeAppliesToAll = {
    expr = addedFlags {
      dotCargoConfig = { build.rustflags = [ "--cfg" ''x="y"'' ]; };
      targetFeatures = [ "fma" ];
      crateConfig = { extraRustcOpts = [ "--cfg" "crate_config" ]; };
    };
    expected = lib.genAttrs [ "root" "dep" "pm" "build_dep" ] (_: {
      extraRustcOpts = [ "--cfg" ''x=\"y\"'' "-C target-feature=+fma" "--cfg" "crate_config" ];
      extraRustcOptsForBuildRs = [ "--cfg" ''x=\"y\"'' ];
    });
  };

  # When cross-compiling, only the crates built for the host platform get
  # them, not build scripts, proc-macros and build dependencies. cfg(...)
  # is evaluated for the host platform.
  testCrossAppliesToHostPlatformCrates = {
    expr = addedFlags {
      pkgs' = pkgsCross;
      dotCargoConfig = {
        target."cfg(target_arch = \"${pkgsCross.stdenv.hostPlatform.rust.platform.arch}\")".rustflags = [ "host" ];
        target."cfg(target_arch = \"${pkgs.stdenv.hostPlatform.rust.platform.arch}\")".rustflags = [ "build" ];
      };
    };
    expected = {
      root = { extraRustcOpts = [ "host" ]; extraRustcOptsForBuildRs = [ ]; };
      dep = { extraRustcOpts = [ "host" ]; extraRustcOptsForBuildRs = [ ]; };
      pm = { extraRustcOpts = [ ]; extraRustcOptsForBuildRs = [ ]; };
      build_dep = { extraRustcOpts = [ ]; extraRustcOptsForBuildRs = [ ]; };
    };
  };

  # `[profile.*]` only counts where profiles are applied (not in JSON mode).
  testMayHaveAppliedSettingsProfiles = {
    expr = map
      (appliesProfiles: map (dotCargoConfigLib.mayHaveAppliedSettings { inherit appliesProfiles; }) [
        "[profile.release]\nlto = true"
        "profile.dev.debug = 0"
        "[profiles]\nx = 1"
      ])
      [ false true ];
    expected = [ [ false false false ] [ true true false ] ];
  };

  testProfilesNotIgnoredWhereApplied = {
    expr = dotCargoConfigLib.ignoredSettingsWarnings { appliesProfiles = true; } { profile.release.lto = true; };
    expected = [ ];
  };

  # The profiles of .cargo/config.toml are merged over those of Cargo.toml,
  # and `cargoProfiles` over them.
  testProfilesFromCargoConfig = {
    expr =
      let
        c2n = pkgs.callPackage ../default.nix {
          inherit crates;
          dotCargoConfig = {
            profile.release = { opt-level = 2; debug = 1; };
            profile.small = { inherits = "release"; opt-level = "s"; };
          };
          cargoProfiles.release.debug = 2;
        };
      in
      {
        release = { inherit (c2n.resolvedCargoProfiles.release) opt-level debug; };
        small = { inherit (c2n.resolvedCargoProfiles.small) opt-level debug; };
        warnings = c2n.dotCargoConfigResolved.warnings;
      };
    expected = {
      release = { opt-level = 2; debug = 2; };
      # Starts with `release` including `cargoProfiles`.
      small = { opt-level = "s"; debug = 2; };
      warnings = [ ];
    };
  };
}
