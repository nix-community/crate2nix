# Profile settings changed from Nix, with cargo's built-in defaults.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig = {
    cargoProfileDefaults = true;
    cargoProfiles = {
      release.package."*".debug-assertions = true;
    };
  };
}).rootCrate.build
