# Builds and tests the `flake-binary` template, for its stub and for a
# workspace with two members (as after `nix flake init` in an existing
# workspace), the two setups of the "Recommended setup" page of the docs, with
# rust-overlay and with fenix, and the build-std recipe, with this crate2nix.
# Returns an attribute set of checks.
#
# Calls each flake.nix with the inputs of crate2nix's flake, except for
# rust-overlay, which comes from the template's flake.lock, and fenix, which is
# locked below, so that they are no inputs of crate2nix's flake.
# (The other checks avoid `fetchTree`, see crate2nix/flake-module.nix.)
#
# So it doesn't test the other inputs in the template's flake.lock: after
# updating that file, run `nix flake init` with the template and the commands
# of its welcome text in a new directory. It also doesn't test the nixpkgs
# version of the flakes, the shell commands of the pages and the section
# "Without flake-parts".
{ lib, system, crate2nix, nixpkgs, flake-parts }:
let
  template = ../templates/flake-binary;
  page = ../docs/src/content/docs/10_getting_started/10_recommended_setup.mdx;
  pkgs = nixpkgs.legacyPackages.${system};

  lock = builtins.fromJSON (builtins.readFile (template + "/flake.lock"));
  # The commit of crate2nix that `nix flake init` gives users, and the latest
  # release (see RELEASE.md).
  templateCrate2nix = lock.nodes.${lock.nodes.${lock.root}.inputs.crate2nix}.locked;
  ownLock = builtins.fromJSON (builtins.readFile ../flake.lock);
  stableCrate2nix = ownLock.nodes.${ownLock.nodes.${ownLock.root}.inputs.crate2nix_stable}.locked;
  rustOverlaySource = builtins.fetchTree lock.nodes.${lock.nodes.${lock.root}.inputs.rust-overlay}.locked;
  rust-overlay = rustOverlaySource // (import "${rustOverlaySource}/flake.nix").outputs {
    self = rust-overlay;
    inherit nixpkgs;
  };
  # `nix flake update` doesn't update this. For a newer `channel` in
  # rust-toolchain.toml, it may need to be newer, too.
  fenixSource = builtins.fetchTree {
    type = "github";
    owner = "nix-community";
    repo = "fenix";
    rev = "2c8aa5a4973099bf80e8664a6203ac5f35341036";
    narHash = "sha256-2mOv+iADHthGudua47k93zLVeMyb23pFHTNLpfVqjp8=";
  };
  fenix = fenixSource // (import "${fenixSource}/flake.nix").outputs {
    self = fenix;
    inherit nixpkgs;
    rust-analyzer-src = throw "The setups don't use fenix's rust-analyzer.";
  };

  # The inputs that the flakes may declare.
  urls = {
    crate2nix = "github:nix-community/crate2nix";
    fenix = "github:nix-community/fenix";
    flake-parts = "github:hercules-ci/flake-parts";
    rust-overlay = "github:oxalica/rust-overlay";
  };

  # The first code block after `marker` in the page.
  codeAfterIn = page: marker:
    let
      afterMarker = lib.splitString marker (builtins.readFile page);
      blocks = lib.splitString "\n```" (lib.concatStringsSep marker (lib.tail afterMarker));
      # Without the language in the first line.
      lines = lib.splitString "\n" (lib.elemAt blocks 1);
    in
    assert lib.assertMsg (lib.length afterMarker > 1) "${toString page} has no ${marker}";
    pkgs.writeText "code" (lib.concatStringsSep "\n" (lib.tail lines) + "\n");

  codeAfter = codeAfterIn page;

  # The project of the template with the files of the page.
  setupFromPage = tab: builtins.path {
    name = "setup-${tab}";
    path = "${pkgs.runCommand "setup-${tab}" { } ''
      mkdir $out
      cp -r ${template}/{Cargo.toml,Cargo.lock,src} $out/
      cp ${codeAfter "<TabItem label=\"${tab}\">"} $out/flake.nix
      cp ${codeAfter "`crate2nix-config.nix`, next to `Cargo.nix`:"} $out/crate2nix-config.nix
      cp ${codeAfter "`rust-toolchain.toml`:"} $out/rust-toolchain.toml
    ''}";
  };

  # The workspace of flake-template-workspace with the files of the template,
  # as `nix flake init` adds them.
  workspaceSetup = builtins.path {
    name = "setup-workspace";
    path = "${pkgs.runCommand "setup-workspace" { } ''
      cp -r ${./flake-template-workspace} $out
      chmod -R u+w $out
      cp ${template}/{flake.nix,crate2nix-config.nix,rust-toolchain.toml} $out/
    ''}";
  };

  # `crates`: the local crates, each with the packages `<crate>` and
  # `<crate>-doc` and the checks `-clippy` and `-tests`. `main`: the package to check the toolchain of. `run`: a
  # script that runs the packages and checks their output.
  testSetup =
    { name
    , source
    , inputNames
    , crates ? [ "rustnix" ]
    , main ? "rustnix"
    , run ? packages: ''
        ${lib.getExe packages.default} | grep 'Hello Nix flake!'
      ''
    }:
    let
      flakeOf = outPath:
        let
          # Without the inputs that the flake.nix must not need.
          inputs = { inherit self crate2nix nixpkgs flake-parts; }
            // lib.getAttrs inputNames { inherit rust-overlay fenix; };
          outputs = (import (outPath + "/flake.nix")).outputs inputs;
          self = outputs // { inherit inputs outputs outPath; sourceInfo = { inherit outPath; }; };
        in
        outputs;

      declared = lib.mapAttrs (_: input: input.url) (import (source + "/flake.nix")).inputs;
      expected = lib.getAttrs ([ "crate2nix" "flake-parts" ] ++ inputNames) urls;

      # Before `Cargo.nix` exists, the dev shell has what generates it.
      initial = flakeOf source;
      tools = initial.devShells.${system}.default.nativeBuildInputs;
      toolchains = lib.filter (tool: tool != crate2nix.packages.${system}.default) tools;

      # With the `Cargo.nix` that the documented command generates. (Without
      # network, with the vendored crates of `generatedCargoNix`.)
      generated = crate2nix.tools.${system}.generatedCargoNix { inherit name; src = source; };
      project = pkgs.runCommand "${name}-with-cargo-nix" { } ''
        cp -r ${source} $out
        chmod -R u+w $out
        cp -r $out project
        cd project
        export CARGO_HOME=$TMPDIR/cargo-home HOME=$TMPDIR
        mkdir $CARGO_HOME
        cp ${generated}/cargo/config $CARGO_HOME/config.toml
        export PATH=${lib.makeBinPath tools}:$PATH
        crate2nix generate
        cp Cargo.nix $out/
      '';
      outputs = flakeOf project;
      checks = outputs.checks.${system};
      packages = outputs.packages.${system};
      package = packages.${main};
      expectedChecks = [ "cargo-nix-up-to-date" ]
        ++ lib.concatMap (crate: [ "${crate}-clippy" "${crate}-tests" ]) crates;
      channel = (lib.importTOML (source + "/rust-toolchain.toml")).toolchain.channel;
    in
    assert lib.assertMsg
      (removeAttrs declared [ "nixpkgs" ] == expected && lib.hasPrefix "github:NixOS/nixpkgs/" declared.nixpkgs)
      "${name} declares other inputs than expected: ${builtins.toJSON declared}";
    assert initial.checks.${system} == { };
    assert lib.assertMsg
      (builtins.attrNames checks == lib.sort lib.lessThan expectedChecks)
      "${name} has other checks: ${toString (builtins.attrNames checks)}";
    assert lib.assertMsg
      (builtins.attrNames packages == lib.sort lib.lessThan (crates ++ map (crate: "${crate}-doc") crates ++ [ "default" "doc" ]))
      "${name} has other packages: ${toString (builtins.attrNames packages)}";
    assert lib.assertMsg
      (lib.length toolchains == 1 && lib.elem (lib.head toolchains) package.nativeBuildInputs)
      "${name} does not build the crates with the toolchain of its dev shell.";
    pkgs.runCommand name { checks = builtins.attrValues checks; } ''
      ${run packages}
      ${lib.head toolchains}/bin/rustc --version | grep -F 'rustc ${channel} '
      touch $out
    '';
in
{
  build-std =
    let
      block = codeAfterIn ../docs/src/content/docs/35_toolchains/40_build_std.md;
      generated = crate2nix.tools.${system}.generatedCargoNix {
        name = "build-std-app";
        src = template;
      };
      project = pkgs.runCommand "build-std-example" { } ''
        mkdir $out
        cp -r ${template}/{Cargo.toml,Cargo.lock,src} $out/
        cp ${generated}/crate/Cargo-generated.nix $out/Cargo.nix
        cp ${block "## Build and use the sysroot"} $out/build.nix
        echo '{ pkgs, inputs }:' > $out/default.nix
        cat ${block "## Use one toolchain"} >> $out/default.nix
      '';
      app = import project {
        pkgs = pkgs.extend rust-overlay.overlays.default;
        inputs = { inherit crate2nix; };
      };
      # A successful build alone could also use the prebuilt std.
      # buildRustCrate folds its arguments into the rustc commands.
      sysrootFlags = crate:
        lib.unique (lib.filter (lib.hasPrefix "--sysroot=") (lib.splitString " " crate.buildPhase));
      sysroot = lib.removePrefix "--sysroot=" (lib.head (sysrootFlags app));
    in
    assert lib.length (sysrootFlags app) == 1;
    assert lib.all (dep: sysrootFlags dep == sysrootFlags app) app.dependencies;
    pkgs.runCommand "build-std" { } ''
      test -L ${sysroot}/lib/rustlib/${pkgs.stdenv.hostPlatform.rust.rustcTarget}/lib/libstd-*.rlib
      ${app}/bin/rustnix | grep -F 'Hello Nix flake!'
      touch $out
    '';

  # Users of the template get the latest release, not some commit of master.
  flake-template-locks-release =
    pkgs.runCommand "flake-template-locks-release" { } (
      if templateCrate2nix.rev == stableCrate2nix.rev then "touch $out" else ''
        echo "templates/flake-binary/flake.lock locks crate2nix at ${templateCrate2nix.rev}," >&2
        echo "but the input crate2nix_stable of flake.nix, the latest release, is at" >&2
        echo "${stableCrate2nix.rev}. After a release, lock the template to it, see RELEASE.md." >&2
        exit 1
      ''
    );

  flake-template = testSetup {
    name = "flake-template";
    source = template;
    inputNames = [ "rust-overlay" ];
  };
  # `nix run .#<member>` and `nix build` in a workspace without a root crate.
  flake-template-workspace = testSetup {
    name = "flake-template-workspace";
    source = workspaceSetup;
    inputNames = [ "rust-overlay" ];
    crates = [ "greeting" "hello" ];
    main = "hello";
    run = packages: ''
      ${lib.getExe packages.hello} | grep 'Hello Nix workspace!'
      ${packages.default}/bin/hello | grep 'Hello Nix workspace!'
    '';
  };
  recommended-setup-rust-overlay = testSetup {
    name = "recommended-setup-rust-overlay";
    source = setupFromPage "rust-overlay";
    inputNames = [ "rust-overlay" ];
  };
  recommended-setup-fenix = testSetup {
    name = "recommended-setup-fenix";
    source = setupFromPage "fenix";
    inputNames = [ "fenix" ];
  };
}
