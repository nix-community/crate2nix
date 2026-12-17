# A Rust library for JavaScript, built like `wasm-pack build` does, but
# without cargo: Cargo.nix builds every crate for wasm32-unknown-unknown,
# then the wasm-bindgen command line makes the JavaScript bindings from the
# library's .wasm.
#
# The result has the bindings for Node.js in lib/ and bin/hello_wasm, which
# calls them with node. For a web page, take `--target web` (or `bundler`)
# instead of `--target nodejs`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
let
  inherit (pkgs) lib;
  tools = pkgs.callPackage ../../tools.nix { };

  # nixpkgs' wasm platform. Its rustc target is wasm32-unknown-unknown, for
  # which nixpkgs' rustc has the standard library.
  wasmPkgs = pkgs.pkgsCross.wasm32-unknown-none;

  cargoNix = wasmPkgs.callPackage generatedCargoNix {
    # The crates of the wasm platform build without a C compiler for wasm:
    # rustc links with its own rust-lld. Build scripts and proc macros build
    # for the build platform, as in any cross build.
    #
    # crate2nix's buildRustCrate with `defaultTargetCfgFromRustc` tells build
    # scripts the target's atomics and features as cargo does. Without it,
    # wasm-bindgen's build script doesn't see reference-types, and the
    # command line fails with "failed to find intrinsics to enable
    # `clone_ref` function".
    buildRustCrateForPkgs = p:
      (tools.buildRustCrateForPkgs p).override ({
        defaultTargetCfgFromRustc = true;
      } // lib.optionalAttrs p.stdenv.hostPlatform.isWasm {
        stdenv = p.stdenvNoCC;
      });
  };
  wasm = cargoNix.rootCrate.build;

  # The command line must be the version of the wasm-bindgen crate.
  wasmBindgen = pkgs.wasm-bindgen-cli_0_2_130;
  lockedVersion =
    (lib.findFirst (p: p.name == "wasm-bindgen") null
      (lib.importTOML ./Cargo.lock).package).version;
in
assert lib.assertMsg (lockedVersion == wasmBindgen.version)
  "Cargo.lock has wasm-bindgen ${lockedVersion}, the command line is ${wasmBindgen.version}";
pkgs.runCommand "hello_wasm"
{
  nativeBuildInputs = [ wasmBindgen ];
  passthru = { inherit wasm; };
  crateName = "hello_wasm";
} ''
  # buildRustCrate names the library with its metadata hash:
  # lib/hello_wasm-<hash>.wasm.
  wasm-bindgen --target nodejs --out-name hello_wasm --out-dir $out/lib \
    ${wasm.lib}/lib/hello_wasm-*.wasm

  mkdir -p $out/bin
  cat >$out/bin/hello_wasm <<EOS
  #!${pkgs.runtimeShell}
  exec ${pkgs.nodejs}/bin/node -e 'console.log(require("$out/lib/hello_wasm.js").greet("crate2nix"))'
  EOS
  chmod +x $out/bin/hello_wasm
''
