# crate2nix's flake-parts module (nix/flake-module.nix): `perSystem.crate2nix`
# calls the Cargo.nix with `crate2nix.config` and crate2nix's library.
# Evaluated without flake-parts: `perSystem` is a module of its own.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, lib ? pkgs.lib
, generatedCargoNix
}:
let
  perSystem = (import ../../nix/flake-module.nix { }).perSystem;
  evaluateWith = module: lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      # Declared by flake-parts.
      {
        options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; };
        options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; };
      }
      module
      { crate2nix.cargoNix = generatedCargoNix; }
      # Two definitions merge as modules.
      { crate2nix.config.rootFeatures = [ "default" ]; }
      { crate2nix.config.rootFeatures = [ "extra" ]; }
      { crate2nix.config.baseConfig = "0.16"; }
    ];
  };
  evaluated = evaluateWith { };
  # Packages are off by default.
  enabled = evaluateWith {
    crate2nix.packages.enable = true;
  };
  cargoNix = evaluated.config.crate2nix.cargoNixResult;
  # Without `crate2nix.config`, no crate2nixConfig is passed: only
  # crate2nix-config.nix applies.
  withoutConfig = (lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { crate2nix.cargoNix = generatedCargoNix; }
    ];
  }).config.crate2nix.cargoNixResult;
  # The checks of Cargo.nix, off by default: the base config "0.16" enables
  # the tests of the members.
  withChecks = evaluateWith {
    crate2nix.checks.enable = true;
  };
  # With nixpkgs' buildRustCrate, which can't document crates, there is no
  # `"<member>-doc"` package, so that the packages evaluate.
  withNixpkgsBuilder = evaluateWith {
    crate2nix.packages.enable = true;
    crate2nix.args.buildRustCrateForPkgs = p: p.buildRustCrate;
  };
  # A stand-in for a Cargo.nix of a workspace with the members `names`,
  # among them: `foo`; `foo-doc` or `doc`, which keep their packages;
  # `hidden` with nothing to document (`doc = false` for its library and its
  # binary); `tool`, which only has a binary. `withWorkspaceDoc = false`
  # stands for an older Cargo.nix without `allWorkspaceMembersDoc`.
  stubPackages = { names, withWorkspaceDoc ? true }: (lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      {
        crate2nix.packages.enable = true;
        crate2nix.cargoNix = builtins.toFile "Cargo.nix" ''
          { ... }:
          let
            marker = { builder = "crate2nix"; features = [ "rustdoc" ]; };
            member = name: {
              packageId = name;
              build = { build = name; crate2nix = marker; };
              docWithDependencies = { docWithDependencies = name; };
            };
            workspaceMembers = builtins.listToAttrs (map
              (name: { inherit name; value = member name; })
              ${lib.generators.toPretty { multiline = false; } names});
          in
          {
            inherit workspaceMembers;
            allWorkspaceMembers.members = builtins.mapAttrs (_: m: m.build) workspaceMembers;
            ${lib.optionalString withWorkspaceDoc "allWorkspaceMembersDoc = { allWorkspaceMembersDoc = true; };"}
            internal.crates = {
              foo.hasLib = true;
              foo-doc.hasLib = true;
              doc.hasLib = true;
              hidden = { hasLib = true; libDoc = false; crateBin = [ { name = "hidden"; doc = false; } ]; };
              tool = { hasLib = false; crateBin = [ { name = "tool"; } ]; };
            };
          }
        '';
      }
    ];
  }).config.packages;
  stub = stubPackages { names = [ "foo" "foo-doc" "hidden" "tool" ]; };
  # A member named `doc` keeps its package.
  stubWithDocMember = stubPackages { names = [ "doc" "hidden" ]; };
  # Without any docs, there is no `doc` package.
  stubWithoutDocs = stubPackages { names = [ "hidden" ]; };
  # Nor without `allWorkspaceMembersDoc`.
  stubOld = stubPackages { names = [ "foo" ]; withWorkspaceDoc = false; };
  # The flake's own packages win over the module's.
  overridden = evaluateWith {
    crate2nix.packages.enable = true;
    packages.default = pkgs.hello;
  };
  # `toolchain` of the config builds the crates, here with nixpkgs' rustc in
  # another derivation.
  toolchain = p: p.symlinkJoin {
    name = "test-toolchain";
    paths = [ p.rustc p.cargo ];
  };
  withToolchain = (evaluateWith {
    crate2nix.config.toolchain.package = toolchain;
  }).config.crate2nix.cargoNixResult.rootCrate.build;
  # Before `crate2nix generate`: no packages and checks, but the rest of the
  # flake evaluates.
  withoutFile = (lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      {
        crate2nix = {
          cargoNix = ./no-such-Cargo.nix;
          packages.enable = true;
          checks.enable = true;
        };
      }
    ];
  }).config;
  # The check generates with the cargo of `toolchain`, also for a `Cargo.nix`
  # of an older crate2nix without `crate2nixConfig`.
  upToDateCheck = module: (lib.evalModules {
    modules = [
      perSystem
      { _module.args.pkgs = pkgs; }
      { options.packages = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { options.checks = lib.mkOption { type = lib.types.lazyAttrsOf lib.types.raw; default = { }; }; }
      { crate2nix.upToDateCheck = { enable = true; src = ../..; }; }
      { crate2nix.config.toolchain.package = toolchain; }
      module
    ];
  }).config.checks.cargo-nix-up-to-date.nativeBuildInputs;
in
assert builtins.elem (toolchain pkgs.pkgsBuildHost)
  (upToDateCheck { crate2nix.cargoNix = ../codegen/Cargo.nix; });
assert builtins.elem pkgs.cargo
  (upToDateCheck { crate2nix.cargoNix = ./old-Cargo.nix; });
assert withoutFile.packages == { } && withoutFile.checks == { };
assert builtins.elem (toolchain pkgs.pkgsBuildHost) withToolchain.nativeBuildInputs;
assert withoutConfig.crate2nixConfig.baseConfig == null;
assert withoutConfig.crate2nixConfig.rootFeatures == [ "default" ];
assert overridden.config.packages.default == pkgs.hello;
assert cargoNix.crate2nixConfig.baseConfig == "0.16";
assert evaluated.config.packages == { };
assert evaluated.config.checks == { };
assert builtins.attrNames withChecks.config.checks == [ "crate2nix_config-tests" ];
assert withChecks.config.checks.crate2nix_config-tests.drvPath == cargoNix.workspaceMembers.crate2nix_config.checks.tests.drvPath;
# `doc`, the workspace's docs, also with a single member.
assert builtins.attrNames enabled.config.packages == [ "crate2nix_config" "crate2nix_config-doc" "default" "doc" ];
assert enabled.config.packages.default.drvPath == cargoNix.rootCrate.build.drvPath;
assert enabled.config.packages.crate2nix_config-doc.drvPath == cargoNix.rootCrate.docWithDependencies.drvPath;
assert enabled.config.packages.doc.drvPath == cargoNix.allWorkspaceMembersDoc.drvPath;
assert builtins.attrNames withNixpkgsBuilder.config.packages == [ "crate2nix_config" "default" ];
assert builtins.attrNames stub == [ "default" "doc" "foo" "foo-doc" "foo-doc-doc" "hidden" "tool" "tool-doc" ];
assert stub.foo-doc.build == "foo-doc";
assert stub.foo-doc-doc == { docWithDependencies = "foo-doc"; };
assert stub.tool-doc == { docWithDependencies = "tool"; };
assert stub.doc == { allWorkspaceMembersDoc = true; };
assert builtins.attrNames stubWithDocMember == [ "default" "doc" "doc-doc" "hidden" ];
assert stubWithDocMember.doc.build == "doc";
assert stubWithDocMember.doc-doc == { docWithDependencies = "doc"; };
assert builtins.attrNames stubWithoutDocs == [ "default" "hidden" ];
assert builtins.attrNames stubOld == [ "default" "foo" "foo-doc" ];
# Builds the `"<member>-doc"` package: the docs of the binary and of the
# library that it depends on; and the `doc` package, whose index.html
# redirects to the docs of the root crate.
pkgs.symlinkJoin {
  name = "crate2nix_config-with-doc";
  paths = [ cargoNix.rootCrate.build ];
  passthru = { inherit (cargoNix.rootCrate.build) crateName; };
  postBuild = ''
    doc=${enabled.config.packages.crate2nix_config-doc}/share/doc
    test -e $doc/crate2nix_config/index.html
    test -e $doc/crate2nix_config_lib/index.html
    ws=${enabled.config.packages.doc}/share/doc
    grep -qF 'url=crate2nix_config/index.html' $ws/index.html
    test -e $ws/crate2nix_config/index.html
    test -e $ws/crate2nix_config_lib/index.html
  '';
}
