# The `rustflags` of a profile (cargo's unstable `profile-rustflags`),
# replaced by those of `package."*"`.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig.cargoProfiles.release = {
    rustflags = [ "--cfg" "profile_rustflags" ];
    package."*".rustflags = [ ];
  };
}).rootCrate.build
