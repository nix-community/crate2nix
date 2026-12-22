# Tests `crate2nix.addToDevshells` of the flake-parts module (devshells.nix)
# with the real devshell and flake-parts of crate2nix's flake inputs: cargo
# builds and tests the `dev_inputs` sample in shells of devshell. Returns an
# attribute set of checks.
{ lib, system, crate2nix, nixpkgs, flake-parts, devshell }:
let
  pkgs = nixpkgs.legacyPackages.${system};
  src = ../sample_projects/dev_inputs;
  generated = crate2nix.tools.${system}.generatedCargoNix {
    name = "devshells";
    inherit src;
  };

  # The `devShells` of a flake with `perSystem`.
  devShellsOf = { imports ? [ devshell.flakeModule ], perSystem }:
    let
      outputs = flake-parts.lib.mkFlake { inputs = { inherit self nixpkgs; }; } {
        systems = [ system ];
        imports = [ crate2nix.flakeModules.default ] ++ imports;
        inherit perSystem;
      };
      self = outputs // { inherit outputs; inputs = { inherit nixpkgs; }; outPath = src; sourceInfo.outPath = src; };
    in
    outputs.devShells.${system};

  # Programs for the scripts below. The shells see no others.
  tools = [ pkgs.coreutils pkgs.gnugrep ];
  plain.packages = tools ++ [ pkgs.jq ];

  shells = devShellsOf {
    perSystem = {
      crate2nix.cargoNix = generated;
      crate2nix.addToDevshells = [ "default" "own-values" ];
      # A tool that stdenv has, too.
      crate2nix.config.crates.tool.devInputs.inputs = [ pkgs.patchelf ];
      devshells = {
        # The user's packages are merged with those of the crates.
        default.packages = tools ++ [ pkgs.jq ];
        # The user's values and programs win.
        own-values = {
          packages = tools ++ [ (pkgs.writeShellScriptBin "hello" "echo my hello") ];
          env = [
            { name = "APP_GREETING"; value = "hello from the shell"; }
            { name = "TOOL_MODE"; unset = true; }
            { name = "PKG_CONFIG_PATH"; prefix = "/my/pkgconfig"; }
          ];
        };
        inherit plain;
      };
    };
  };

  # Runs `script` in `shell` as the shell's `entrypoint` does it, without any
  # variables of this build but one that the shell adds to.
  runIn = shell: script: ''
    env -i HOME="$PWD" PRJ_ROOT="$PWD" TMPDIR="$TMPDIR" PATH=/path-not-set \
      PKG_CONFIG_PATH=/inherited/pkgconfig \
      ${shell}/entrypoint bash -euo pipefail ${pkgs.writeText "script" script}
  '';

  # Without devshell's module.
  withoutDevshell = addToDevshells: devShellsOf {
    imports = [ ];
    perSystem.crate2nix = { cargoNix = generated; inherit addToDevshells; };
  };

  # Before `crate2nix generate`, the shell works without the crates' inputs.
  withoutCargoNix = devShellsOf {
    perSystem = {
      crate2nix.cargoNix = ./no-such-Cargo.nix;
      crate2nix.addToDevshells = [ "plain" ];
      devshells = { inherit plain; };
    };
  };

  # The same shell in a flake that doesn't use the option.
  unused = devShellsOf {
    perSystem = { crate2nix.cargoNix = generated; devshells = { inherit plain; }; };
  };
in
{
  devshells =
    assert withoutDevshell [ ] == { };
    assert lib.assertMsg (!(builtins.tryEval (withoutDevshell [ "default" ]).default.drvPath).success)
      "addToDevshells without devshell's flake-parts module isn't an error";
    # Other shells stay as they are.
    assert shells.plain.drvPath == unused.plain.drvPath;
    assert withoutCargoNix.plain.drvPath == unused.plain.drvPath;
    pkgs.runCommand "devshells" { } ''
      cp -r --no-preserve=mode ${src} src
      cd src

      ${runIn shells.default ''
        # The package of the user.
        jq --version
        # Libraries that build scripts find with pkg-config, also for the
        # dev-dependencies, and variables of crate2nix-config.nix.
        cargo test --offline --workspace
        cargo run --offline -p dev_inputs | tee run.log
        grep -F "it's \$generated, hello from the config" run.log
        cargo run --offline -p tool | grep '^development$'
        # `devInputs.inputs`
        hello | grep 'Hello, world!'
        patchelf --version
        # The C compiler finds headers and libraries without pkg-config.
        printf '%s\n' '#include <zlib.h>' 'int main(void) { return zlibVersion()[0] != ZLIB_VERSION[0]; }' > zlib.c
        cc zlib.c -lz -o zlib-test
        ./zlib-test
        # The inherited value is kept.
        [[ "$PKG_CONFIG_PATH" == /nix/store/*:/inherited/pkgconfig ]]
      ''}

      ${runIn shells.own-values ''
        test "$APP_GREETING" = "hello from the shell"
        test -z "''${TOOL_MODE+x}"
        test "$CODEGEN_TEMPLATE" = "it's \$generated"
        [[ "$PKG_CONFIG_PATH" == /my/pkgconfig:/inherited/pkgconfig:/nix/store/* ]]
        pkg-config --exists zlib liblz4
        test "$(hello)" = "my hello"
      ''}
      touch $out
    '';
}
