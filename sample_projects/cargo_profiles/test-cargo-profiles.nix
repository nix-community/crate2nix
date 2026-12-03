# Profile settings changed from Nix.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  cargoProfiles = {
    release.package."*".debug-assertions = true;
  };
}).rootCrate.build
