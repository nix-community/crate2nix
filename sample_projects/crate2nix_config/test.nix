# A crate2nixConfig argument is merged with crate2nix-config.nix like any
# two modules.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig = { lib, ... }: {
    crates.crate2nix_config.extraRustcOpts = [ "--cfg" "c2n_root" ];
    # crate2nix-config.nix sets it, too: without a priority, the two
    # values would be a conflict.
    crates."crate2nix_config_lib@0.1".env.C2N_LIB_ENV = lib.mkForce "from-argument";
  };
}).rootCrate.build
