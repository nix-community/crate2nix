# Profiles applied without cargo's defaults (`cargoProfileDefaults = false`,
# the default) don't build dependencies with `-C embed-bitcode=no`, so LTO
# added with `extraRustcOpts` still works.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  cargoProfile = "release";
  crateConfig = crate: pkgs.lib.optionalAttrs (crate.crateName == "cargo_profiles") {
    extraRustcOpts = [ "-C" "lto" ];
  };
}).rootCrate.build
