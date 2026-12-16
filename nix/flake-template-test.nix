# Builds and tests the `flake-binary` template with this crate2nix.
#
# Calls the template's flake.nix with the inputs of crate2nix's flake, except
# for rust-overlay, which comes from the template's flake.lock, so that it is
# no input of crate2nix's flake.
# (The other checks avoid `fetchTree`, see crate2nix/flake-module.nix.)
#
# So it doesn't test the other inputs in the template's flake.lock: after
# updating that file, run `nix flake check` in a copy of the template.
{ lib, system, crate2nix, nixpkgs, flake-parts }:
let
  template = ../templates/flake-binary;
  pkgs = nixpkgs.legacyPackages.${system};
  lock = builtins.fromJSON (builtins.readFile (template + "/flake.lock"));
  rustOverlaySource = builtins.fetchTree lock.nodes.${lock.nodes.${lock.root}.inputs.rust-overlay}.locked;
  rust-overlay = rustOverlaySource // (import "${rustOverlaySource}/flake.nix").outputs {
    self = rust-overlay;
    inherit nixpkgs;
  };
  flakeOf = outPath:
    let
      inputs = { inherit self crate2nix nixpkgs flake-parts rust-overlay; };
      outputs = (import (outPath + "/flake.nix")).outputs inputs;
      self = outputs // { inherit inputs outputs outPath; sourceInfo = { inherit outPath; }; };
    in
    outputs;

  # As after `nix flake init`: the dev shell has what generates `Cargo.nix`.
  initial = flakeOf template;
  devShell = initial.devShells.${system}.default;

  # With the `Cargo.nix` that the commands of the template's welcome text
  # generate. (Without network, with the vendored crates of
  # `generatedCargoNix`.)
  generated = crate2nix.tools.${system}.generatedCargoNix { name = "template"; src = template; };
  project = pkgs.runCommand "template-with-cargo-nix" { } ''
    cp -r ${template} $out
    chmod u+w $out
    cp -r $out project
    cd project
    export CARGO_HOME=$TMPDIR/cargo-home HOME=$TMPDIR
    mkdir $CARGO_HOME
    cp ${generated}/cargo/config $CARGO_HOME/config.toml
    export PATH=${lib.makeBinPath devShell.nativeBuildInputs}:$PATH
    crate2nix generate
    cp Cargo.nix $out/
  '';
  inherit (flakeOf project) checks packages;
in
assert initial.checks.${system} == { };
assert lib.assertMsg
  (builtins.attrNames checks.${system} == [ "cargo-nix-up-to-date" "rustnix-clippy" "rustnix-tests" ])
  "The flake-binary template has other checks: ${toString (builtins.attrNames checks.${system})}";
# The crates are built with the toolchain of rust-toolchain.toml.
assert lib.assertMsg
  (lib.elem
    ((rust-overlay.lib.mkRustBin { } pkgs).fromRustupToolchainFile (template + "/rust-toolchain.toml"))
    packages.${system}.default.nativeBuildInputs)
  "The flake-binary template does not build crates with the toolchain of its rust-toolchain.toml.";
pkgs.runCommand "flake-template" { checks = builtins.attrValues checks.${system}; } ''
  ${packages.${system}.default}/bin/rustnix | grep 'Hello Nix flake!'
  touch $out
''
