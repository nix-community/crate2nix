# Profiles applied without cargo's defaults (`cargoProfileDefaults = false`,
# the default) don't build dependencies with `-C embed-bitcode=no`, so LTO
# added with `extraRustcOpts` for one crate still works.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig = {
    cargoProfile = "release";
    crates.cargo_profiles.extraRustcOpts = [ "-C" "lto" ];
  };
}).rootCrate.build
