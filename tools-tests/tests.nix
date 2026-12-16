# Unit tests for the internal helpers of tools.nix.
#
# Run with `./nix-test.sh ./tools-tests/default.nix` or as part of
# `nix flake check` (`tools-unit-tests`).
{ pkgs
, lib
}:
let
  tools = pkgs.callPackage ../tools.nix { };
  inherit (tools) internal buildRustCrateLib;
  crate2nixBuildRustCrate = tools.buildRustCrateForPkgs pkgs;
  # As if a later version supported "someFeature".
  buildRustCrateWithSomeFeature = crate2nixBuildRustCrate // {
    crate2nix = buildRustCrateLib.marker // { features = [ "someFeature" ]; };
  };
in
{
  # hasWorkspaceTrue tests

  testHasWorkspaceTrue_directTrue = {
    expr = internal.hasWorkspaceTrue { workspace = true; };
    expected = true;
  };

  testHasWorkspaceTrue_directFalse = {
    expr = internal.hasWorkspaceTrue { workspace = false; };
    expected = false;
  };

  testHasWorkspaceTrue_noWorkspaceField = {
    expr = internal.hasWorkspaceTrue { version = "1.0"; };
    expected = false;
  };

  testHasWorkspaceTrue_nestedInDependencies = {
    expr = internal.hasWorkspaceTrue {
      dependencies = {
        serde = { workspace = true; };
      };
    };
    expected = true;
  };

  testHasWorkspaceTrue_deeplyNested = {
    expr = internal.hasWorkspaceTrue {
      target = {
        "cfg(unix)" = {
          dependencies = {
            libc = { workspace = true; };
          };
        };
      };
    };
    expected = true;
  };

  testHasWorkspaceTrue_inList = {
    expr = internal.hasWorkspaceTrue [
      { version = "1.0"; }
      { workspace = true; }
    ];
    expected = true;
  };

  testHasWorkspaceTrue_emptyAttrset = {
    expr = internal.hasWorkspaceTrue { };
    expected = false;
  };

  testHasWorkspaceTrue_string = {
    expr = internal.hasWorkspaceTrue "1.0";
    expected = false;
  };

  # resolveDependency tests

  testResolveDependency_simpleWorkspaceTrue = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; features = [ "derive" ]; }; }
      "serde"
      { workspace = true; };
    expected = { version = "1.0"; features = [ "derive" ]; };
  };

  testResolveDependency_workspaceWithStringVersion = {
    expr = internal.resolveDependency
      { serde = "1.0"; }
      "serde"
      { workspace = true; };
    expected = { version = "1.0"; };
  };

  testResolveDependency_workspaceWithOverrides = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; }; }
      "serde"
      { workspace = true; features = [ "derive" ]; };
    expected = { version = "1.0"; features = [ "derive" ]; };
  };

  testResolveDependency_nonWorkspaceDep = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; }; }
      "other"
      { version = "2.0"; };
    expected = { version = "2.0"; };
  };

  testResolveDependency_stringDep = {
    expr = internal.resolveDependency
      { }
      "serde"
      "1.0";
    expected = "1.0";
  };

  # resolveWorkspaceInheritance tests

  testResolveWorkspaceInheritance_packageVersion = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = {
          name = "my-crate";
          version = { workspace = true; };
        };
      }
      {
        workspace = {
          package = { version = "1.2.3"; };
        };
      };
    expected = {
      package = {
        name = "my-crate";
        version = "1.2.3";
      };
    };
  };

  testResolveWorkspaceInheritance_dependencies = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = { name = "my-crate"; };
        dependencies = {
          serde = { workspace = true; };
          other = { version = "2.0"; };
        };
      }
      {
        workspace = {
          dependencies = {
            serde = { version = "1.0"; features = [ "derive" ]; };
          };
        };
      };
    expected = {
      package = { name = "my-crate"; };
      dependencies = {
        serde = { version = "1.0"; features = [ "derive" ]; };
        other = { version = "2.0"; };
      };
    };
  };

  testResolveWorkspaceInheritance_targetDependencies = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = { name = "my-crate"; };
        target = {
          "cfg(unix)" = {
            dependencies = {
              libc = { workspace = true; };
            };
          };
        };
      }
      {
        workspace = {
          dependencies = {
            libc = "0.2";
          };
        };
      };
    expected = {
      package = { name = "my-crate"; };
      target = {
        "cfg(unix)" = {
          dependencies = {
            libc = { version = "0.2"; };
          };
        };
      };
    };
  };

  testResolveWorkspaceInheritance_devDependencies = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = { name = "my-crate"; };
        dev-dependencies = {
          tokio-test = { workspace = true; };
        };
      }
      {
        workspace = {
          dependencies = {
            tokio-test = { version = "0.4"; };
          };
        };
      };
    expected = {
      package = { name = "my-crate"; };
      dev-dependencies = {
        tokio-test = { version = "0.4"; };
      };
    };
  };

  testResolveWorkspaceInheritance_buildDependencies = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = { name = "my-crate"; };
        build-dependencies = {
          cc = { workspace = true; };
        };
      }
      {
        workspace = {
          dependencies = {
            cc = "1.0";
          };
        };
      };
    expected = {
      package = { name = "my-crate"; };
      build-dependencies = {
        cc = { version = "1.0"; };
      };
    };
  };

  testResolveWorkspaceInheritance_preservesExtraFields = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = { name = "my-crate"; };
        lib = { crate-type = [ "cdylib" ]; };
        features = { full = [ "serde" ]; };
      }
      {
        workspace = { };
      };
    expected = {
      package = { name = "my-crate"; };
      lib = { crate-type = [ "cdylib" ]; };
      features = { full = [ "serde" ]; };
    };
  };

  testResolveWorkspaceInheritance_noDependenciesSection = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = { name = "my-crate"; version = "1.0.0"; };
      }
      {
        workspace = { };
      };
    expected = {
      package = { name = "my-crate"; version = "1.0.0"; };
    };
  };

  # Cargo's inheritance rules for dependencies, see
  # https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html#inheriting-a-dependency-from-a-workspace

  testResolveDependency_featuresAreAdditive = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; features = [ "derive" ]; }; }
      "serde"
      { workspace = true; features = [ "rc" ]; };
    expected = { version = "1.0"; features = [ "derive" "rc" ]; };
  };

  testResolveDependency_featuresWithStringVersion = {
    expr = internal.resolveDependency
      { serde = "1.0"; }
      "serde"
      { workspace = true; features = [ "rc" ]; optional = true; };
    expected = { version = "1.0"; features = [ "rc" ]; optional = true; };
  };

  testResolveDependency_optionalFromMember = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; }; }
      "serde"
      { workspace = true; optional = true; };
    expected = { version = "1.0"; optional = true; };
  };

  testResolveDependency_memberCanEnableDefaultFeatures = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; default-features = false; }; }
      "serde"
      { workspace = true; default-features = true; };
    expected = { version = "1.0"; default-features = true; };
  };

  testResolveDependency_memberCannotDisableDefaultFeatures = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; }; }
      "serde"
      { workspace = true; default-features = false; };
    expected = { version = "1.0"; };
  };

  testResolveDependency_memberCannotDisableExplicitDefaultFeatures = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; default-features = true; }; }
      "serde"
      { workspace = true; default-features = false; };
    expected = { version = "1.0"; default-features = true; };
  };

  testResolveDependency_workspaceDisablesDefaultFeatures = {
    expr = internal.resolveDependency
      { serde = { version = "1.0"; default_features = false; }; }
      "serde"
      { workspace = true; };
    expected = { version = "1.0"; default-features = false; };
  };

  testResolveDependency_renamedPackage = {
    expr = internal.resolveDependency
      { my_serde = { version = "1.0"; package = "serde"; }; }
      "my_serde"
      { workspace = true; };
    expected = { version = "1.0"; package = "serde"; };
  };

  testResolveDependency_gitDependency = {
    expr = internal.resolveDependency
      { foo = { git = "https://example.com/foo"; rev = "abc"; }; }
      "foo"
      { workspace = true; };
    expected = { git = "https://example.com/foo"; rev = "abc"; };
  };

  testResolveDependency_pathIsRebased = {
    expr = internal.resolveDependencyWith { pathToWorkspaceRoot = "../.."; }
      { sibling = { path = "crates/sibling"; version = "0.1.0"; }; }
      "sibling"
      { workspace = true; };
    expected = { path = "../../crates/sibling"; version = "0.1.0"; };
  };

  testResolveDependency_absolutePathIsKept = {
    expr = internal.resolveDependencyWith { pathToWorkspaceRoot = "../.."; }
      { sibling = { path = "/abs/sibling"; }; }
      "sibling"
      { workspace = true; };
    expected = { path = "/abs/sibling"; };
  };

  testResolveDependency_pathAtWorkspaceRoot = {
    expr = internal.resolveDependency
      { sibling = { path = "crates/sibling"; }; }
      "sibling"
      { workspace = true; };
    expected = { path = "crates/sibling"; };
  };

  testResolveDependency_missingWorkspaceDependency = {
    expr = builtins.tryEval (internal.resolveDependency { } "serde" { workspace = true; });
    expected = { success = false; value = false; };
  };

  testResolveWorkspaceInheritance_allPackageFields = {
    expr = internal.resolveWorkspaceInheritanceWith { pathToWorkspaceRoot = ".."; }
      {
        package = {
          name = "my-crate";
          version = { workspace = true; };
          edition = { workspace = true; };
          license = { workspace = true; };
          rust-version = { workspace = true; };
          authors = { workspace = true; };
          readme = { workspace = true; };
          license-file = { workspace = true; };
          publish = { workspace = true; };
        };
      }
      {
        workspace.package = {
          version = "1.2.3";
          edition = "2021";
          license = "MIT";
          rust-version = "1.70";
          authors = [ "Someone" ];
          readme = "README.md";
          license-file = "LICENSE";
          publish = false;
        };
      };
    expected = {
      package = {
        name = "my-crate";
        version = "1.2.3";
        edition = "2021";
        license = "MIT";
        rust-version = "1.70";
        authors = [ "Someone" ];
        readme = "../README.md";
        license-file = "../LICENSE";
        publish = false;
      };
    };
  };

  testResolveWorkspaceInheritance_missingPackageField = {
    expr = builtins.tryEval (builtins.deepSeq
      (internal.resolveWorkspaceInheritance
        { package = { name = "my-crate"; version = { workspace = true; }; }; }
        { workspace = { }; })
      true);
    expected = { success = false; value = false; };
  };

  testResolveWorkspaceInheritance_lints = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = { name = "my-crate"; };
        lints = { workspace = true; };
      }
      {
        workspace.lints = { rust = { unsafe_code = "forbid"; }; };
      };
    expected = {
      package = { name = "my-crate"; };
      lints = { rust = { unsafe_code = "forbid"; }; };
    };
  };

  testResolveWorkspaceInheritance_pathDependenciesAreRebased = {
    expr = internal.resolveWorkspaceInheritanceWith { pathToWorkspaceRoot = "../.."; }
      {
        package = { name = "my-crate"; };
        dependencies = {
          sibling = { workspace = true; };
          local = { path = "../local"; };
        };
        target."cfg(unix)".dev-dependencies = {
          sibling = { workspace = true; features = [ "extra" ]; };
        };
      }
      {
        workspace.dependencies = {
          sibling = { path = "crates/sibling"; version = "0.1.0"; };
        };
      };
    expected = {
      package = { name = "my-crate"; };
      dependencies = {
        sibling = { path = "../../crates/sibling"; version = "0.1.0"; };
        local = { path = "../local"; };
      };
      target."cfg(unix)".dev-dependencies = {
        sibling = { path = "../../crates/sibling"; version = "0.1.0"; features = [ "extra" ]; };
      };
    };
  };

  # A workspace root that is also a package: the result must be standalone.
  testResolveWorkspaceInheritance_dropsWorkspaceTables = {
    expr =
      let
        cargoToml = {
          package = {
            name = "root-crate";
            version = { workspace = true; };
          };
          workspace = {
            members = [ "a" ];
            package = { version = "1.0.0"; };
          };
        };
      in
      internal.resolveWorkspaceInheritance cargoToml cargoToml;
    expected = {
      package = {
        name = "root-crate";
        version = "1.0.0";
      };
    };
  };

  testResolveWorkspaceInheritance_dropsPackageWorkspace = {
    expr = internal.resolveWorkspaceInheritance
      {
        package = {
          name = "my-crate";
          workspace = "../..";
          version = { workspace = true; };
        };
      }
      { workspace.package = { version = "1.0.0"; }; };
    expected = {
      package = {
        name = "my-crate";
        version = "1.0.0";
      };
    };
  };

  # normalizeRelativePath

  testNormalizeRelativePath = {
    expr = map internal.normalizeRelativePath [ "a/b/../c/." "a/.." "" "./a//b/" "a/../.." ];
    expected = [ "a/c" "" "" "a/b" null ];
  };

  # findWorkspaceRoot

  testFindWorkspaceRoot_member =
    let
      src = toString ./fixtures/workspace;
      crateDir = "crates/member";
      root = internal.findWorkspaceRoot src crateDir
        (builtins.fromTOML (builtins.readFile "${src}/${crateDir}/Cargo.toml"));
    in
    {
      expr = { inherit (root) dir pathToWorkspaceRoot; version = root.cargoToml.workspace.package.version; };
      expected = { dir = ""; pathToWorkspaceRoot = "../.."; version = "1.2.3"; };
    };

  testFindWorkspaceRoot_explicit =
    let
      src = toString ./fixtures/workspace;
      crateDir = "crates/explicit";
      root = internal.findWorkspaceRoot src crateDir
        (builtins.fromTOML (builtins.readFile "${src}/${crateDir}/Cargo.toml"));
    in
    {
      expr = { inherit (root) dir pathToWorkspaceRoot; };
      expected = { dir = ""; pathToWorkspaceRoot = "../.."; };
    };

  # The closest workspace root wins, which may be the crate itself.
  testFindWorkspaceRoot_crateIsRoot =
    let
      src = toString ./fixtures/workspace;
      crateDir = "nested_root";
      root = internal.findWorkspaceRoot src crateDir
        (builtins.fromTOML (builtins.readFile "${src}/${crateDir}/Cargo.toml"));
    in
    {
      expr = { inherit (root) dir pathToWorkspaceRoot; version = root.cargoToml.workspace.package.version; };
      expected = { dir = "nested_root"; pathToWorkspaceRoot = ""; version = "0.1.0"; };
    };

  testFindWorkspaceRoot_none = {
    expr = internal.findWorkspaceRoot (toString ./fixtures/no_workspace) ""
      (builtins.fromTOML (builtins.readFile ./fixtures/no_workspace/Cargo.toml));
    expected = null;
  };

  # An explicit `package.workspace` must not escape the source.
  testFindWorkspaceRoot_explicitOutsideOfSource = {
    expr = internal.findWorkspaceRoot (toString ./fixtures/no_workspace) ""
      { package = { name = "x"; workspace = ".."; }; };
    expected = null;
  };

  # Cargo ignores other keys of a member, e.g. `version`, with a warning.
  testResolveDependency_ignoresOtherMemberKeys = {
    expr = internal.resolveDependency
      { foo = "1"; }
      "foo"
      { workspace = true; version = "2"; path = "../foo"; optional = true; };
    expected = { version = "1"; optional = true; };
  };

  # crate2nix's buildRustCrate (nix/build-rust-crate)

  testBuildRustCrate_isCrate2nix = {
    expr = buildRustCrateLib.isCrate2nixBuildRustCrate crate2nixBuildRustCrate;
    expected = true;
  };

  testBuildRustCrate_isCrate2nixAfterOverride = {
    expr = buildRustCrateLib.isCrate2nixBuildRustCrate
      (crate2nixBuildRustCrate.override { defaultCrateOverrides = { }; });
    expected = true;
  };

  testBuildRustCrate_nixpkgsIsNotCrate2nix = {
    expr = buildRustCrateLib.isCrate2nixBuildRustCrate pkgs.buildRustCrate;
    expected = false;
  };

  testBuildRustCrate_lambdaIsNotCrate2nix = {
    expr = buildRustCrateLib.isCrate2nixBuildRustCrate (crate: crate);
    expected = false;
  };

  testBuildRustCrate_marksDerivations = {
    expr = (crate2nixBuildRustCrate {
      crateName = "foo";
      version = "0.1.0";
      src = ./fixtures/no_workspace;
    }).crate2nix.builder;
    expected = "crate2nix";
  };

  # `.override` passes its arguments on, e.g. a different rustc.
  testBuildRustCrate_overrideRustc =
    let
      crate = { crateName = "foo"; version = "0.1.0"; src = ./fixtures/no_workspace; };
      fakeRustc = pkgs.writeShellScriptBin "rustc" "exit 1";
      overridden = crate2nixBuildRustCrate.override { rustc = fakeRustc; };
    in
    {
      expr = {
        changed = (overridden crate).drvPath != (crate2nixBuildRustCrate crate).drvPath;
        usesRustc = lib.hasInfix (builtins.unsafeDiscardStringContext (toString fakeRustc))
          (builtins.unsafeDiscardStringContext (builtins.toJSON (overridden crate).nativeBuildInputs));
      };
      expected = { changed = true; usesRustc = true; };
    };

  # The toolchain comes from the package set of the build platform: it runs
  # there and compiles for the target.
  testBuildRustCrate_withToolchain =
    let
      pkgsCross = pkgs.pkgsCross.${if pkgs.stdenv.hostPlatform.isAarch64 then "gnu64" else "aarch64-multiplatform"};
      toolchain = p: p.symlinkJoin {
        name = "toolchain-${p.stdenv.hostPlatform.system}-for-${p.stdenv.targetPlatform.system}";
        paths = [ ];
      };
      toolchainsFor = p:
        lib.unique (map (i: i.name) (lib.filter (i: lib.hasPrefix "toolchain-" (i.name or ""))
          (tools.buildRustCrateForPkgsWithToolchain toolchain p {
            crateName = "foo";
            version = "0.1.0";
            src = ./fixtures/no_workspace;
          }).nativeBuildInputs));
      build = pkgs.stdenv.hostPlatform.system;
    in
    {
      expr = lib.mapAttrs (_: toolchainsFor) {
        native = pkgs;
        cross = pkgsCross;
        crossBuildPackages = pkgsCross.buildPackages;
      };
      expected = {
        native = [ "toolchain-${build}-for-${build}" ];
        cross = [ "toolchain-${build}-for-${pkgsCross.stdenv.hostPlatform.system}" ];
        crossBuildPackages = [ "toolchain-${build}-for-${build}" ];
      };
    };

  testBuildRustCrate_withToolchain_isCrate2nix = {
    expr = buildRustCrateLib.isCrate2nixBuildRustCrate
      (tools.buildRustCrateForPkgsWithToolchain (p: p.rustc) pkgs);
    expected = true;
  };

  testBuildRustCrate_withToolchain_needsFunction = {
    expr = builtins.tryEval (tools.buildRustCrateForPkgsWithToolchain pkgs.rustc);
    expected = { success = false; value = false; };
  };

  testBuildRustCrate_supportsFeature_unknown = {
    expr = buildRustCrateLib.supportsFeature "doesNotExist" crate2nixBuildRustCrate;
    expected = false;
  };

  testBuildRustCrate_supportsFeature_known = {
    expr = buildRustCrateLib.supportsFeature "someFeature" buildRustCrateWithSomeFeature;
    expected = true;
  };

  testBuildRustCrate_supportsFeature_nixpkgs = {
    expr = buildRustCrateLib.supportsFeature "someFeature" pkgs.buildRustCrate;
    expected = false;
  };

  testBuildRustCrate_requireFeature_supported = {
    expr = (buildRustCrateLib.requireFeature "someFeature" buildRustCrateWithSomeFeature).crate2nix.features;
    expected = [ "someFeature" ];
  };

  testBuildRustCrate_requireFeature_unsupported = {
    expr = builtins.tryEval (buildRustCrateLib.requireFeature "doesNotExist" crate2nixBuildRustCrate);
    expected = { success = false; value = false; };
  };

  testBuildRustCrate_requireFeature_nixpkgs = {
    expr = builtins.tryEval (buildRustCrateLib.requireFeature "someFeature" pkgs.buildRustCrate);
    expected = { success = false; value = false; };
  };
}
