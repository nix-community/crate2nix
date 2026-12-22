# `rustProjectJson`: the crates that the evaluation knows. See `rust_project`
# in tests.nix for the whole file, with rust-analyzer.
{ pkgs, lib, ... }:
let
  cargoNixLib = import ../lib.nix;

  crate = name: attrs: {
    crateName = name;
    version = "1.2.3-rc.1";
    edition = "2021";
    sha256 = lib.fakeSha256;
  } // attrs;
  member = name: attrs: removeAttrs
    (crate name ({ localCrate = "/crates/${name}"; hasLib = true; } // attrs)) [ "sha256" ];
  dep = packageId: { name = packageId; inherit packageId; };

  # A member of each kind, and dependencies.
  crates = {
    app = member "app" {
      localCrate = "";
      hasLib = false;
      authors = [ "A <a@example.com>" "B" ];
      crateBin = [{ name = "app"; path = "src/main.rs"; requiredFeatures = [ ]; }];
      testTargets = [{ name = "it"; path = "tests/it.rs"; }];
      examples = [{ name = "ex"; path = "examples/ex.rs"; }];
      benches = [{ name = "be"; path = "benches/be.rs"; }];
      dependencies = [
        ((dep "my-util") // { features = [ "extra" ]; })
        ((dep "json-dep") // { rename = "other-json"; })
        ((dep "windows") // { target = { target, ... }: target.os == "windows"; })
        # Not enabled.
        ((dep "unused") // { optional = true; })
      ];
      devDependencies = [ (dep "testing") ];
      features.default = [ ];
    };
    my-util = member "my-util" {
      dependencies = [ (dep "macros") ((dep "optional") // { optional = true; }) ];
      # `testing` depends on this one.
      devDependencies = [ (dep "testing") (dep "dev-only") ];
      features = { extra = [ "dep:optional" ]; };
    };
    testing = member "testing" {
      crateBin = [{ name = "one"; path = "src/bin/one.rs"; } { name = "two"; path = "src/bin/two.rs"; }];
      dependencies = [ (dep "my-util") ];
      hasBuildScript = true;
      buildDependencies = [ (dep "generator") ];
    };
    macros = member "macros" { procMacro = true; dependencies = [ (dep "quote") ]; };
    json-dep = crate "json-dep" { libName = "json"; libPath = "lib.rs"; dependencies = [ (dep "quote") ]; };
    quote = crate "quote" { };
    generator = crate "generator" { hasBuildScript = true; };
    dev-only = crate "dev-only" { };
    optional = crate "optional" { };
    windows = crate "windows" { };
    unused = crate "unused" { };
  };

  cargoNixWith =
    { config ? { }
    , pkgs' ? pkgs
    , crates' ? crates
    , members ? [ "app" "my-util" "testing" "macros" ]
    , dotCargoConfigDirs ? [ ]
    }: cargoNixLib.cargoNix {
      cargoNixArgs = { };
      args = {
        pkgs = pkgs';
        inherit lib;
        inherit (pkgs') fetchurl stdenv defaultCrateOverrides;
        buildRustCrateForPkgs = p: p.buildRustCrate;
        rootFeatures = [ "default" ];
        strictDeprecation = false;
        targetFeatures = [ ];
        extraTargetFlags = { };
        release = true;
        crate2nixConfig = config;
        crate2nixConfigFile = null;
      };
      # Any directory: nothing is built.
      localCratesSrc = _: ./dotCargoConfig;
      resolverVersion = "2";
      workspaceMembers = lib.genAttrs members (id: id);
      profilesFromCargoToml = { };
      inherit dotCargoConfigDirs;
      cargoMetadataFeatureOptions = [ ];
      crates = crates';
    };
  projectOf = args: (cargoNixWith args).internal.rustProjectCrates { localCratesSrc = path: /fake/root + path; };
  # The crates by the name and kind that rust-analyzer shows.
  byName = project: builtins.listToAttrs (map (c: lib.nameValuePair c.display_name c) project.crates);
  depsOf = project: lib.mapAttrs
    (_: c: builtins.listToAttrs
      (map (d: lib.nameValuePair d.name (builtins.elemAt project.crates d.crate).display_name) c.deps))
    (byName project);
  project = projectOf { };
  named = byName project;
  fails = value: !(builtins.tryEval (builtins.deepSeq value true)).success;
in
{
  # Each crate once, the libraries first, without those that aren't built on
  # this platform.
  testCrates = {
    expr = map (c: c.display_name) project.crates;
    expected = [
      "macros"
      "my_util"
      "testing"
      "json"
      "quote"
      "optional"
      "dev_only"
      "generator"
      "app"
      "it"
      "ex"
      "be"
      "one"
      "two"
      "build_script_build"
    ];
  };

  # With the names of the code, dev-dependencies, and without the cycle that
  # `testing` is in: only the library of `my-util` lacks it.
  testDependencies = {
    expr = depsOf project;
    expected =
      let
        app = { my_util = "my_util"; other_json = "json"; testing = "testing"; };
        testing = { my_util = "my_util"; };
        bin = testing // { testing = "testing"; };
      in
      {
        inherit app testing;
        it = app;
        ex = app;
        be = app;
        one = bin;
        two = bin;
        build_script_build = { generator = "generator"; };
        my_util = { macros = "macros"; dev_only = "dev_only"; optional = "optional"; };
        macros = { quote = "quote"; };
        json = { quote = "quote"; };
        quote = { };
        generator = { };
        dev_only = { };
        optional = { };
      };
  };

  # Members with only dev-dependencies on each other.
  testDevDependencyCycle = {
    expr = depsOf (projectOf {
      members = [ "a" "b" ];
      crates' = {
        a = member "a" { devDependencies = [ (dep "b") ]; };
        b = member "b" { devDependencies = [ (dep "a") ]; };
      };
    });
    expected = { a = { b = "b"; }; b = { }; };
  };

  # The features that any member enables, whatever the builds do.
  testFeatures = {
    expr = map (featureUnification: (byName (projectOf { config = { inherit featureUnification; }; })).my_util.cfg)
      [ "package" "workspace" ];
    expected = [ [ "feature=\"extra\"" ] [ "feature=\"extra\"" ] ];
  };

  testPaths = {
    expr = lib.mapAttrs (_: c: c.root_module) { inherit (named) app it my_util json build_script_build; };
    expected = {
      app = "src/main.rs";
      it = "tests/it.rs";
      my_util = "crates/my-util/src/lib.rs";
      json = "@crate2nix-src@/lib.rs";
      build_script_build = "crates/testing/build.rs";
    };
  };

  # The workspace root isn't the directory of Cargo.nix.
  testPathsFromWorkspaceRoot = {
    expr = lib.mapAttrs (_: c: c.root_module) {
      inherit (byName (projectOf { dotCargoConfigDirs = [ /fake/root/crates/my-util ]; })) app my_util;
    };
    expected = { app = "../../src/main.rs"; my_util = "src/lib.rs"; };
  };

  testMembersAndBuild = {
    expr = {
      members = map (c: c.display_name) (builtins.filter (c: c.is_workspace_member) project.crates);
      build = named.my_util.build;
      kinds = lib.mapAttrs (_: c: c.build.target_kind) (lib.filterAttrs (_: c: c ? build) named);
      dependency = named.json ? build;
      procMacros = map (c: c.display_name) (builtins.filter (c: c.is_proc_macro) project.crates);
    };
    expected = {
      members = [ "macros" "my_util" "testing" "app" "it" "ex" "be" "one" "two" "build_script_build" ];
      build = { label = "my-util@1.2.3-rc.1"; build_file = "crates/my-util/Cargo.toml"; target_kind = "lib"; };
      kinds = {
        app = "bin";
        it = "test";
        # *Run* would run another program, or cargo couldn't tell which.
        ex = "lib";
        be = "lib";
        one = "lib";
        two = "lib";
        build_script_build = "lib";
        my_util = "lib";
        testing = "lib";
        macros = "lib";
      };
      dependency = false;
      procMacros = [ "macros" ];
    };
  };

  testEnv = {
    expr =
      let
        env = (byName (projectOf {
          config.crates.app.env = { FROM_CONFIG = "a"; NUMBER = 1; };
        })).app.env;
      in
      {
        inherit (env) CARGO_PKG_VERSION CARGO_PKG_VERSION_PATCH CARGO_PKG_VERSION_PRE CARGO_PKG_AUTHORS
          CARGO_MANIFEST_DIR CARGO_CRATE_NAME CARGO_BIN_NAME FROM_CONFIG NUMBER;
        # No attributes of the derivation.
        others = builtins.filter (n: !(lib.hasPrefix "CARGO_" n)) (builtins.attrNames env);
        exe = named.it.env.CARGO_BIN_EXE_app;
      };
    expected = {
      CARGO_PKG_VERSION = "1.2.3-rc.1";
      CARGO_PKG_VERSION_PATCH = "3";
      CARGO_PKG_VERSION_PRE = "rc.1";
      CARGO_PKG_AUTHORS = "A <a@example.com>:B";
      CARGO_MANIFEST_DIR = ".";
      CARGO_CRATE_NAME = "app";
      CARGO_BIN_NAME = "app";
      FROM_CONFIG = "a";
      NUMBER = "1";
      others = [ "FROM_CONFIG" "NUMBER" ];
      exe = "target/debug/app";
    };
  };

  # Only crates with a build script, and only proc-macros, have to be built.
  testBuilds = {
    expr = {
      scripts = builtins.attrNames (lib.filterAttrs (_: f: f.buildScript != null) project.facts);
      procMacros = builtins.attrNames (lib.filterAttrs (_: f: f.procMacro != null) project.facts);
      # The local one without the crate itself.
      testing = lib.hasSuffix "-build-script" project.facts.testing.buildScript.name;
      # As in the builds.
      macros = project.facts.macros.procMacro.drvPath
        == (cargoNixWith { }).workspaceMembers.macros.build.drvPath;
    };
    expected = { scripts = [ "generator" "testing" ]; procMacros = [ "macros" ]; testing = true; macros = true; };
  };

  # An optional dependency that only the build dependency on `util` enables:
  # the one of the graph for the build platform, which has its features.
  testBuildWithFeatures = {
    expr =
      let
        opt = (projectOf {
          members = [ "a" ];
          crates' = {
            a = member "a" {
              hasBuildScript = true;
              dependencies = [ (dep "util") ];
              buildDependencies = [ ((dep "util") // { features = [ "extra" ]; }) ];
            };
            util = crate "util" {
              dependencies = [ ((dep "opt") // { optional = true; }) ];
              features.extra = [ "dep:opt" ];
            };
            opt = crate "opt" { hasBuildScript = true; features.default = [ ]; };
          };
        }).facts.opt.buildScript;
      in
        opt.crateFeatures or opt.features;
    expected = [ "default" ];
  };

  # Crates for the target have it, those for the build platform don't.
  testCrossTarget = {
    expr = lib.mapAttrs (_: c: c.target or null) {
      inherit (byName (projectOf { pkgs' = pkgs.pkgsCross.aarch64-multiplatform; }))
        app my_util macros quote generator build_script_build;
    };
    expected = {
      app = "aarch64-unknown-linux-gnu";
      my_util = "aarch64-unknown-linux-gnu";
      # Also a dependency of `json-dep`.
      quote = "aarch64-unknown-linux-gnu";
      macros = null;
      generator = null;
      build_script_build = null;
    };
  };

  testLaterCheckValue = {
    expr = map (check: fails (cargoNixWith { config.rustProject = { inherit check; }; }).rustProjectJson.drvPath)
      [ "crate2nix" "clippy" "cargo" null ];
    expected = [ true true false false ];
  };

  testIgnoredSource = {
    expr = map (name: (cargoNixWith { }).internal.sourceFilter "/fake/root/${name}" "regular")
      [ "rust-project.json" "other.json" ];
    expected = [ false true ];
  };
}
