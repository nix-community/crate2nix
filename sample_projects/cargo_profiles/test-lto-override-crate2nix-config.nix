# Like test-lto-override.nix, with the recommended crate2nixConfig: the
# profile as an option and the flag for one crate.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig = {
    cargoProfile = "release";
    crates.cargo_profiles.extraRustcOpts = [ "-C" "lto" ];
  };
}).rootCrate.build
