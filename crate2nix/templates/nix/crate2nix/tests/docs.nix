# The API docs of the workspace members (`doc`, `docWithDependencies`, the
# `docs` check) and crate2nixConfig's `doc` options. The sample project
# sample_projects/api_docs builds them for real, see tests.nix.
{ lib, pkgs, crate2nix }:
let
  crate = name: attrs: {
    crateName = name;
    version = "1.0.0";
    edition = "2021";
    src = "/fake/src/${name}";
  } // attrs;
  local = name: attrs: crate name ({
    localCrate = { relativePath = "/${name}"; src = /fake/src; };
  } // attrs);
  crates = {
    member = local "member" {
      features = {
        default = [ ];
        extra = [ ];
        opt = [ "dep:opt" ];
      };
      cargoLints.rustdoc.broken_intra_doc_links = "deny";
      dependencies = [
        { name = "dep"; packageId = "dep"; }
        { name = "pm"; packageId = "pm"; }
        { name = "nodoc"; packageId = "nodoc"; }
        { name = "dup"; packageId = "dup2"; }
        { name = "opt"; packageId = "opt"; optional = true; }
      ];
      buildDependencies = [{ name = "build_dep"; packageId = "build_dep"; }];
      devDependencies = [{ name = "dev_dep"; packageId = "dev_dep"; }];
    };
    other = local "other" { };
    dep = crate "dep" { dependencies = [{ name = "dup"; packageId = "dup1"; }]; };
    pm = crate "pm" {
      procMacro = true;
      dependencies = [{ name = "pm_dep"; packageId = "pm_dep"; }];
    };
    pm_dep = crate "pm_dep" { };
    # `doc = false` in `[lib]`.
    nodoc = crate "nodoc" { libDoc = false; };
    dup1 = crate "dup" { version = "1.0.0"; };
    dup2 = crate "dup" { version = "2.0.0"; };
    opt = crate "opt" { };
    build_dep = crate "build_dep" { };
    dev_dep = crate "dev_dep" { };
  };

  # A stand-in for crate2nix's buildRustCrate: the "derivation" has the
  # arguments as `args`, and `override` and `overrideAttrs` change them.
  fakeCrateWith = features: args: {
    inherit args;
    name = args.name or "rust_${args.crateName}-${args.version}${lib.optionalString (args ? rustdocOf) "-rustdoc"}";
    outPath = "/fake/${args.crateName}-${args.version}${lib.optionalString (args ? rustdocOf) "-rustdoc"}";
    crate2nix = { builder = "crate2nix"; inherit features; };
    override = f: fakeCrateWith features (args // f args);
    overrideAttrs = f: fakeCrateWith features (args // f args);
  };
  fakeCrate = fakeCrateWith [ "rustdoc" ];

  crate2nixWith = args: pkgs.callPackage ./cargoNixInternal.nix ({
    inherit crates;
    buildRustCrateForPkgs = _: fakeCrate;
    rootFeatures = [ "default" ];
    workspaceMemberIds = [ "member" "other" ];
  } // args);
  with' = modules: crate2nixWith { crate2nixConfigModules = modules; };
  documented = drv: drv.passthru.documentedCrates;
  script = drv: drv.buildCommand;
  # The arguments of the run-rustdoc call of a crate in a script.
  callOf = crate: s:
    let
      lines = builtins.filter (l: lib.hasInfix "/fake/${crate}-" l) (lib.splitString "\n" s);
    in
    lib.trim (builtins.head lines);
  fails = value: !(builtins.tryEval (builtins.deepSeq value value)).success;
  resolvedWith = modules: (with' modules).crate2nixConfigResolved;
  warning = lines: [
    ("crate2nix: these settings of crate2nixConfig have no effect:"
      + lib.concatMapStrings (line: "\n  * ${line}") lines)
  ];
  from = "(in `<unknown-file>`)";
in
{
  # `docWithDependencies` documents the transitive normal dependencies
  # (proc-macros with theirs), after their dependencies; not the build and
  # dev dependencies, not those with `doc = false`, and of several crates
  # with the same library name the newest. `doc` only the member.
  testDocCrates = {
    expr = {
      doc = documented ((crate2nixWith { }).memberDoc "member");
      withDependencies = documented ((crate2nixWith { }).memberDocWithDependencies "member");
    };
    expected = {
      doc = [ "member" ];
      withDependencies = [ "dep" "pm_dep" "pm" "dup2" "member" ];
    };
  };

  # Like in `build`, a crate with `dropDependencies` (a workspace-hack
  # crate) has no dependencies to document.
  testDropDependencies = {
    expr = documented ((with' [{ crates.dep.dropDependencies = true; }]).memberDocWithDependencies "member");
    expected = [ "dep" "pm_dep" "pm" "dup2" "member" ];
  };

  # Of the crates with the library name of the documented member, the
  # member is documented, also if a dependency is newer.
  testRootWins = {
    expr = documented ((crate2nixWith {
      crates = crates // {
        dup1 = local "dup" {
          version = "1.0.0";
          dependencies = [{ name = "dup"; packageId = "dup2"; rename = "dup_two"; }];
        };
      };
      workspaceMemberIds = [ "dup1" ];
    }).memberDocWithDependencies "dup1");
    # Not dup2, a newer `dup`.
    expected = [ "dup1" ];
  };

  # With featureUnification = "workspace", the other features of
  # `doc.features` are resolved once more, too.
  testFeaturesWorkspace = {
    expr = map
      (features: ((crate2nixWith {
        featureUnification = "workspace";
        crate2nixConfigModules = [{ crates.member.doc.features = features; }];
      }).docGraphOf {
        packageId = "member";
        buildGraph = null;
      }).features.member or null)
      [ [ "extra" ] ];
    expected = [ [ "extra" ] ];
  };

  # `doc.includeInDependents = false` leaves a crate out of the
  # `docWithDependencies` of others, but not out of its own.
  testIncludeInDependents = {
    expr = {
      dep = documented ((with' [{ crates.dep.doc.includeInDependents = false; }]).memberDocWithDependencies "member");
      member = documented ((with' [{ allCrates.doc.includeInDependents = false; }]).memberDocWithDependencies "member");
    };
    expected = {
      dep = [ "pm_dep" "pm" "dup2" "member" ];
      member = [ "member" ];
    };
  };

  # The member with its library and binaries, the dependencies only with
  # their library and their lints capped; the flags of `.cargo/config.toml`,
  # then `doc.rustdocFlags`.
  testRustdocCalls =
    let
      s = script ((crate2nixWith {
        dotCargoConfig = { build.rustdocflags = [ "--cfg" "from_cargo_config" ]; };
        crate2nixConfigModules = [{
          allCrates.doc.rustdocFlags = [ "--all" ];
          localCrates.doc.rustdocFlags = [ "--document-private-items" ];
          crates.member.env.MY_VAR = "my value";
        }];
      }).memberDocWithDependencies "member");
    in
    {
      expr = {
        member = callOf "member" s;
        dep = callOf "dep" s;
        env = lib.hasInfix "export MY_VAR='my value'" s;
        index = lib.hasInfix ''url=member/index.html'' s;
      };
      expected = {
        member = ''exec /fake/member-1.0.0-rustdoc/bin/run-rustdoc --out-dir "$out/share/doc" --lib --bins -- --cfg from_cargo_config --all --document-private-items'';
        dep = ''exec /fake/dep-1.0.0-rustdoc/bin/run-rustdoc --out-dir "$out/share/doc" --lib --cap-lints allow -- --cfg from_cargo_config --all'';
        env = true;
        index = true;
      };
    };

  # The `docs` check: `doc` with the lints uncapped and `checks.docs.args`
  # (by default `-Dwarnings`) last, and the `rustdoc` lints of Cargo.toml
  # with `lints = "cargo"`.
  testDocsCheck =
    let
      checksOf = modules: (with' modules).memberChecks "member";
    in
    {
      expr = {
        disabled = checksOf [{ localCrates.doc.rustdocFlags = [ "-x" ]; }] ? docs;
        default = callOf "member" (script (checksOf [{ localCrates.checks.docs.enable = true; }]).docs);
        args = callOf "member" (script (checksOf [{
          localCrates.checks.docs = { enable = true; args = [ "-Wrustdoc::all" ]; };
          localCrates.doc.rustdocFlags = [ "--flag" ];
        }]).docs);
        # With `lints = "cargo"`, the `rustdoc` table of `[lints]` is added
        # to the crate's lints.
        docLints = lib.mapAttrs (_: drv: (builtins.head drv.passthru.rustdocDerivations).args.lints or null) {
          cargo = (with' [{ localCrates.lints = "cargo"; }]).memberDoc "member";
          none = (with' [ ]).memberDoc "member";
          # A crate without `[lints]` in its Cargo.toml.
          noTable = (with' [{ localCrates.lints = "cargo"; }]).memberDoc "other";
        };
        name = (checksOf [{ localCrates.checks.docs.enable = true; }]).docs.name;
        flat = builtins.attrNames ((with' [{ localCrates.checks.docs.enable = true; }]).sharedMemberChecks {
          member = "member";
        });
      };
      expected = {
        disabled = false;
        default = ''exec /fake/member-1.0.0-rustdoc/bin/run-rustdoc --out-dir "$out/share/doc" --lib --bins --cap-lints forbid -- -Dwarnings'';
        args = ''exec /fake/member-1.0.0-rustdoc/bin/run-rustdoc --out-dir "$out/share/doc" --lib --bins --cap-lints forbid -- --flag -Wrustdoc::all'';
        docLints = { cargo = { rustdoc.broken_intra_doc_links = "deny"; }; none = null; noTable = null; };
        name = "rust_member-1.0.0-docs";
        flat = [ "member-docs" ];
      };
    };

  # `doc.features`: "build" uses the graph of `build`; "all" and a list
  # resolve the features once more, also for the dependencies, which
  # `docWithDependencies` then documents.
  testFeatures =
    let
      rootOf = modules: lib.last ((with' modules).docCrates {
        graph = (with' modules).docGraphOf {
          packageId = "member";
          buildGraph = (with' modules).builtRustCratesWithFeatures {
            packageId = "member";
            features = [ "default" ];
            runTests = false;
          };
        };
        packageId = "member";
        withDependencies = false;
      });
      featuresOf = modules: (rootOf modules).drv.args.features;
    in
    {
      expr = {
        build = featuresOf [ ];
        all = featuresOf [{ crates.member.doc.features = "all"; }];
        list = featuresOf [{ localCrates.doc.features = [ "extra" ]; }];
        allFeatures = (with' [{ crates.member.doc.features = "all"; }]).docFeaturesOf "member";
        sameAsBuild = (with' [{ crates.member.doc.features = [ "default" ]; }]).docFeaturesOf "member";
        withOptional = documented ((with' [{ crates.member.doc.features = [ "opt" ]; }]).memberDocWithDependencies "member");
        metadata = fails ((crate2nixWith {
          featureUnification = "metadata";
          crate2nixConfigModules = [{ crates.member.doc.features = "all"; }];
        }).memberDoc "member").buildCommand;
        metadataBuild = documented ((crate2nixWith {
          featureUnification = "metadata";
          crate2nixConfigModules = [{ crates.member.doc.rustdocFlags = [ "-x" ]; }];
        }).memberDoc "member");
      };
      expected = {
        build = [ "default" ];
        all = [ "default" "dep:opt" "extra" "opt" ];
        allFeatures = [ "default" "extra" "opt" ];
        list = [ "extra" ];
        sameAsBuild = null;
        withOptional = [ "dep" "pm_dep" "pm" "dup2" "opt" "member" ];
        metadata = true;
        metadataBuild = [ "member" ];
      };
    };

  # `doc` is a block of the layer itself, not of `buildPlatform`,
  # `targetPlatform` or `test.build`, with typos and types reported.
  testValidation =
    let
      errorsOf = modules: (resolvedWith modules).errors;
      hint = "a crate is documented once, for the platform it is built for: set `doc` in the layer itself, not in `buildPlatform`, `targetPlatform` or `test.build`, see https://nix-community.github.io/crate2nix/30_building/50_api_docs/";
    in
    {
      expr = {
        buildPlatform = errorsOf [{ allCrates.buildPlatform.doc.rustdocFlags = [ "-x" ]; }];
        testBuild = errorsOf [{ localCrates.test.build.doc.features = "all"; }];
        typo = errorsOf [{ allCrates.doc.rustdocFlag = [ "-x" ]; }];
        featuresType = map (f: fails ((resolvedWith [{ crates.member.doc.features = f; }]).docFor "member")) [
          "some"
          [ 1 ]
          true
          "all"
          [ "a" ]
        ];
        includeType = fails ((resolvedWith [{ allCrates.doc.includeInDependents = "no"; }]).docFor "dep");
      };
      expected = {
        buildPlatform = [ "`allCrates.buildPlatform.doc` ${from} is not an option: ${hint}" ];
        testBuild = [ "`localCrates.test.build.doc` ${from} is not an option: ${hint}" ];
        typo = [ "`allCrates.doc.rustdocFlag` ${from} is not an option. Did you mean `allCrates.doc.rustdocFlags`?" ];
        featuresType = [ true true true false false ];
        includeType = true;
      };
    };

  # The settings merge per crate like the others: flags concatenate in the
  # order of the layers, single values conflict unless a priority decides.
  testMerging = {
    expr = {
      flags = ((resolvedWith [{
        allCrates.doc.rustdocFlags = [ "all" ];
        dependencyCrates.doc.rustdocFlags = [ "dependencies" ];
        crates.dep.doc.rustdocFlags = [ "dep" ];
      }]).docFor "dep").rustdocFlags;
      defaults = (resolvedWith [{ localCrates.capLints = "warn"; }]).docFor "member";
      includeConflict = fails ((resolvedWith [{
        allCrates.doc.includeInDependents = false;
        crates.dep.doc.includeInDependents = true;
      }]).docFor "dep");
      includePriority = ((resolvedWith [{
        allCrates.doc.includeInDependents = lib.mkDefault false;
        crates.dep.doc.includeInDependents = true;
      }]).docFor "dep").includeInDependents;
      featuresConflict = fails ((resolvedWith [{
        localCrates.doc.features = [ "a" ];
        crates.member.doc.features = [ "b" ];
      }]).docFor "member");
      featuresSame = ((resolvedWith [{
        localCrates.doc.features = [ "a" ];
        crates.member.doc.features = [ "a" ];
      }]).docFor "member").features;
    };
    expected = {
      flags = [ "all" "dependencies" "dep" ];
      defaults = { rustdocFlags = [ ]; includeInDependents = true; features = "build"; };
      includeConflict = true;
      includePriority = true;
      featuresConflict = true;
      featuresSame = [ "a" ];
    };
  };

  # `doc.features` only applies to workspace members; the `docs` check, as
  # the others, only exists for them.
  testFeaturesOnlyForMembers = {
    expr = {
      dependencyCrates = (resolvedWith [{ dependencyCrates.doc.features = "all"; }]).warnings;
      dependency = (resolvedWith [{ crates.dep.doc.features = [ "x" ]; }]).warnings;
      member = (resolvedWith [{ crates.member.doc.features = "all"; localCrates.doc.features = lib.mkDefault [ "x" ]; }]).warnings;
      rustdocFlags = (resolvedWith [{ dependencyCrates.doc.rustdocFlags = [ "-x" ]; }]).warnings;
      check = (resolvedWith [{ crates.dep.checks.docs.enable = true; }]).errors;
    };
    expected = {
      dependencyCrates = warning [
        "`dependencyCrates.doc.features` ${from}: the dependencies are documented with the features that the docs of the members give them."
      ];
      dependency = warning [
        "`crates.\"dep\".doc.features` ${from}: only workspace members are documented with features of their own, but the key matches none."
      ];
      member = [ ];
      rustdocFlags = [ ];
      check = [ "`crates.\"dep\".checks.docs` ${from}: only workspace members have checks, test runs, examples and benchmarks, but the key matches only `dep@1.0.0`." ];
    };
  };

  # `allWorkspaceMembersDoc` (`workspaceDoc`): the members and their normal
  # dependencies in one tree, like `cargo doc --workspace`. A workspace of
  # `member` and of `other`, which depends on `dep` with another feature
  # (`shared`) and on `member`, and of `dup0`, a member with the library
  # name of the dependency `dup`, but older; `bins` is a member whose
  # library has `doc = false`.
  testWorkspaceDoc =
    let
      wsCrates = crates // {
        other = local "other" {
          dependencies = [
            { name = "dep"; packageId = "dep"; features = [ "shared" ]; }
            { name = "member"; packageId = "member"; }
          ];
        };
        dep = crate "dep" {
          features = { shared = [ ]; };
          dependencies = [{ name = "dup"; packageId = "dup1"; }];
        };
        dup0 = local "dup" { version = "0.5.0"; };
        # With the library name of the dependency `pm_dep`, which is still
        # documented.
        bins = local "bins" { libDoc = false; libName = "pm_dep"; crateBin = [{ name = "bins-tool"; path = "src/main.rs"; }]; };
      };
      ids = [ "member" "other" "dup0" "bins" ];
      wsWith = args: crate2nixWith ({
        crates = wsCrates;
        workspaceMemberIds = ids;
      } // args);
      treeWith = args: (wsWith args).workspaceDoc { packageIds = ids; };
      tree = treeWith { };
      graphWith = args: (wsWith args).workspaceDocGraph ids;
    in
    {
      expr = {
        # The dependencies of each member before it, each crate once; the
        # member `dup0` instead of the newer dependency `dup2`.
        documented = documented tree;
        # Members are documented with their binaries; the library of `bins`
        # has `doc = false`.
        member = callOf "member" (script tree);
        bins = callOf "bins" (script tree);
        dep = callOf "dep" (script tree);
        # `doc.includeInDependents = false` leaves a dependency out, but not
        # a member, also if another member depends on it.
        includeInDependents = documented (treeWith {
          crate2nixConfigModules = [{ crates.member.doc.includeInDependents = false; crates.dep.doc.includeInDependents = false; }];
        });
        # Without a root crate, `index.html` lists the members' docs.
        list = lib.hasInfix "for dir in member other dup bins bins_tool; do" (script tree);
        redirect = lib.hasInfix "url=other/index.html" (script tree);
        # With one, it redirects to its docs.
        root = lib.hasInfix "url=other/index.html" (script ((wsWith { }).workspaceDoc {
          packageIds = ids;
          rootPackageId = "other";
        }));
        name = tree.name;
      };
      expected = {
        documented = [ "dep" "pm_dep" "pm" "member" "other" "dup0" "bins" ];
        member = ''exec /fake/member-1.0.0-rustdoc/bin/run-rustdoc --out-dir "$out/share/doc" --lib --bins --'';
        bins = ''exec /fake/bins-1.0.0-rustdoc/bin/run-rustdoc --out-dir "$out/share/doc" --bins --'';
        dep = ''exec /fake/dep-1.0.0-rustdoc/bin/run-rustdoc --out-dir "$out/share/doc" --lib --cap-lints allow --'';
        includeInDependents = [ "pm_dep" "pm" "member" "other" "dup0" "bins" ];
        list = true;
        redirect = false;
        root = true;
        name = "all-workspace-members-doc";
      };
    };

  # The features of `allWorkspaceMembersDoc` are resolved once for all
  # members, as by `cargo doc --workspace`, each member with its
  # `doc.features`: also with featureUnification = "package", a dependency
  # has the union of the features that the members enable, and a member
  # those that the others enable for it.
  testWorkspaceDocFeatures =
    let
      wsCrates = crates // {
        other = local "other" {
          features = { default = [ ]; more = [ ]; };
          dependencies = [
            { name = "dep"; packageId = "dep"; features = [ "shared" ]; }
            { name = "member"; packageId = "member"; features = [ "extra" ]; }
          ];
        };
        dep = crate "dep" {
          features = { shared = [ ]; };
          dependencies = [{ name = "dup"; packageId = "dup1"; }];
        };
      };
      ids = [ "member" "other" ];
      wsWith = featureUnification: modules: crate2nixWith {
        crates = wsCrates;
        workspaceMemberIds = ids;
        inherit featureUnification;
        crate2nixConfigModules = modules;
      };
      featuresWith = featureUnification: modules:
        let
          internal = wsWith featureUnification modules;
          graph = internal.workspaceDocGraph ids;
        in
        lib.genAttrs [ "member" "other" "dep" ] (id: graph.features.${id} or null);
      # The crate graph of `build` of all members with "workspace". The
      # same graph compares equal without being compared deeply (which
      # would compare `pkgs`), other features first.
      isBuildGraph = modules:
        let
          internal = wsWith "workspace" modules;
          graph = internal.workspaceDocGraph ids;
          build = internal.workspaceBuiltRustCrates.build;
        in
        graph.features == build.features && graph == build;
    in
    {
      expr = {
        package = featuresWith "package" [ ];
        workspace = featuresWith "workspace" [ ];
        # Each member with its `doc.features`.
        own = featuresWith "package" [{ crates.member.doc.features = "all"; crates.other.doc.features = [ "more" ]; }];
        # The same for all members.
        same = featuresWith "workspace" [{ localCrates.doc.features = "all"; }];
        # With the features of `build`, the graph of `build`.
        buildGraph = map isBuildGraph [ [ ] [{ crates.member.doc.features = [ "default" ]; }] [{ crates.member.doc.features = "all"; }] ];
        # With "metadata", only the features of `build`.
        metadata = fails ((crate2nixWith {
          crates = wsCrates;
          workspaceMemberIds = ids;
          featureUnification = "metadata";
          crate2nixConfigModules = [{ crates.other.doc.features = "all"; }];
        }).workspaceDoc { packageIds = ids; }).buildCommand;
        # In the docs of a member alone, `dep` has the features of `other`
        # only, with "package".
        alone = ((wsWith "package" [ ]).docGraphOf {
          packageId = "member";
          buildGraph = (wsWith "package" [ ]).builtRustCratesWithFeatures {
            packageId = "member";
            features = [ "default" ];
            runTests = false;
          };
        }).features.dep or null;
      };
      expected = {
        package = { member = [ "default" "extra" ]; other = [ "default" ]; dep = [ "shared" ]; };
        workspace = { member = [ "default" "extra" ]; other = [ "default" ]; dep = [ "shared" ]; };
        own = { member = [ "default" "dep:opt" "extra" "opt" ]; other = [ "more" ]; dep = [ "shared" ]; };
        same = { member = [ "default" "dep:opt" "extra" "opt" ]; other = [ "default" "more" ]; dep = [ "shared" ]; };
        buildGraph = [ true true false ];
        metadata = true;
        alone = [ ];
      };
    };

  # Like `doc`, `allWorkspaceMembersDoc` needs crate2nix's buildRustCrate:
  # an error on use, not on inspection.
  testWorkspaceDocNeedsCrate2nixBuildRustCrate =
    let
      tree = (crate2nixWith { buildRustCrateForPkgs = _: fakeCrateWith [ ]; }).workspaceDoc { packageIds = [ "member" "other" ]; };
    in
    {
      expr = { fails = fails tree.buildCommand; inherit (tree) name; };
      expected = { fails = true; name = "all-workspace-members-doc"; };
    };

  # Documenting needs crate2nix's buildRustCrate.
  testNeedsCrate2nixBuildRustCrate = {
    expr = {
      other = fails ((crate2nixWith { buildRustCrateForPkgs = _: fakeCrateWith [ ]; }).memberDoc "member").buildCommand;
      ours = fails ((crate2nixWith { }).memberDoc "member").buildCommand;
    };
    expected = { other = true; ours = false; };
  };

  # The derivation of a crate for its docs doesn't run the hooks after the
  # build, as nothing is compiled.
  testRustdocDerivation = {
    expr =
      let
        d = (crate2nixWith { }).rustdocDerivation {
          drv = fakeCrate { crateName = "c"; version = "1"; postInstall = "wrapProgram $out/bin/c"; lints.rust.x = "deny"; };
          extraLints.rustdoc.y = "warn";
        };
      in
      { inherit (d.args) postInstall lints; rustdocOf = d.args.rustdocOf.args.crateName; };
    expected = { postInstall = ""; lints = { rust.x = "deny"; rustdoc.y = "warn"; }; rustdocOf = "c"; };
  };
}
