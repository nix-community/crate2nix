# This example uses a pinned upstream Kani release bundle and its matching
# nightly toolchain. It is independent of the regular test suite:
{
  pkgs ? import ../../nix/nixpkgs.nix { config = { }; },
}:
let
  inherit (pkgs) lib;
  tools = pkgs.callPackage ../../tools.nix { };

  rustOverlay = builtins.fetchTree {
    type = "github";
    owner = "oxalica";
    repo = "rust-overlay";
    rev = "d0e019d9543f0f1215a3d961fc4dca59aa29c638";
    narHash = "sha256-Tzgol+o9+V4lK99r4AERI4pyFoZwg6Si2xUd1wc/WQU=";
  };
  rustPkgs = pkgs.extend (import rustOverlay);
  # Kani requires the exact same compiler version as the ordinary Rust
  # toolchain which builds the proc-macros and build dependencies.
  toolchain = rustPkgs.rust-bin.nightly."2025-11-21".minimal;
  kani = pkgs.stdenv.mkDerivation {
    pname = "kani";
    version = "0.67.0";
    src = pkgs.fetchurl {
      url = "https://github.com/model-checking/kani/releases/download/kani-0.67.0/kani-0.67.0-x86_64-unknown-linux-gnu.tar.gz";
      sha256 = "3b5f7afd3b51603ee720db7bc1bc4fe46b5a4f5d36daad9939c4b4c658b51ac0";
    };
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [
      pkgs.stdenv.cc.cc.lib
      toolchain
    ];
    dontBuild = true;
    dontStrip = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -r . "$out"
      ln -s ${toolchain} "$out/toolchain"
      ln -s kani-driver "$out/bin/kani"
      runHook postInstall
    '';
    preFixup = ''
      addAutoPatchelfSearchPath ${toolchain}/lib
    '';
  };

  # Build scripts live in the derivation of the crate that owns them.
  # They must be ordinary executables, and only target crates receive
  # --kani-compiler, so dispatch on that flag rather than on the platform.
  driver = pkgs.writeShellScriptBin "rustc" ''
    for arg in "$@"; do
      if [[ "$arg" == "--kani-compiler" ]]; then
        exec ${kani}/bin/kani-compiler "$@"
      fi
    done
    exec ${toolchain}/bin/rustc "$@"
  '';

  # Adapted from base_rustc_flags and kani_rustc_flags in Kani 0.67.0's
  # kani-driver/src/call_single_file.rs.
  kaniFlags = [
    "-Coverflow-checks=on"
    "-Zunstable-options"
    "-Ztrim-diagnostic-paths=no"
    "-Zhuman_readable_cgu_names"
    "-Zalways-encode-mir"
    "--cfg=kani"
    "-Zcrate-attr=feature(register_tool)"
    "-Zcrate-attr=register_tool(kanitool)"
    "--sysroot"
    "${kani}"
    "-L"
    "${kani}/lib"
    "--extern"
    "kani"
    "--extern"
    "noprelude:std=${kani}/lib/libstd.rlib"
    "-Cpanic=abort"
    "-Csymbol-mangling-version=v0"
    "-Zpanic_abort_tests=yes"
    "-Zmir-enable-passes=-RemoveStorageMarkers"
    "--check-cfg=cfg(kani)"
    "--kani-compiler"
  ];

  generated = tools.generatedCargoNix {
    name = "kani-target-platform";
    src = ./.;
  };
  config = {
    toolchain.package = _: toolchain;
    featureUnification = "workspace";
    buildRustCrateForPkgs = tools.buildRustCrateForPkgs;
    applyCargoProfiles = true;
    cargoProfile = "dev";
  };
  normal = (pkgs.callPackage generated { crate2nixConfig = config; }).rootCrate.build;
  verified =
    (pkgs.callPackage generated {
      crate2nixConfig = config // {
        allCrates.targetPlatform = {
          extraRustcOpts = kaniFlags;
          overrideBuildRustCrateArgs = _: { rust = driver; };
        };
      };
    }).rootCrate.build;

  dependency =
    drv: name:
    lib.findFirst (d: d.crateName == name) (throw "missing dependency ${name}") drv.dependencies;
  macroOf = drv: dependency drv "macros";
  dependencyDirs = lib.concatMapStringsSep " " (d: "-Ldependency=${d.lib}/lib") verified.completeDeps;
in
assert pkgs.stdenv.buildPlatform.system == "x86_64-linux";
assert pkgs.stdenv.hostPlatform.system == "x86_64-linux";
assert (macroOf verified).drvPath == (macroOf normal).drvPath;
assert (dependency verified "shared").drvPath != (dependency (macroOf verified) "shared").drvPath;
pkgs.runCommand "crate2nix-kani-target-platform"
  {
    nativeBuildInputs = [
      kani
      pkgs.stdenv.cc
    ];
  }
  ''
    # Kani's standalone driver proves the harness using the library graph
    # compiled by crate2nix, rather than recompiling that graph with Cargo.
    export RUSTFLAGS="${dependencyDirs} --extern kani_target_platform=${verified.lib}/lib/libkani_target_platform-${verified.metadata}.rlib"
    cp ${./harness.rs} harness.rs
    kani --output-format=terse harness.rs | tee "$out"
    grep -E 'Complete - 1 successfully verified harnesses' "$out"
  ''
