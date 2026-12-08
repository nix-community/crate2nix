# A crate2nixConfig argument is merged with crate2nix-config.nix.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig = {
    crates.crate2nix_config.extraRustcOpts = [ "--cfg" "c2n_root" ];
    crates."crate2nix_config_lib@0.1".env.C2N_LIB_ENV = "from-argument";
  };
}).rootCrate.build
