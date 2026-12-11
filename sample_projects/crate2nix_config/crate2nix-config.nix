# Picked up by the generated Cargo.nix next to it as a crate2nixConfig
# module: `--cfg c2n_local` for the crates of the workspace, and an
# environment variable for compiling the library.
{
  localCrates.extraRustcOpts = [ "--cfg" "c2n_local" ];
  crates.crate2nix_config_lib.env.C2N_LIB_ENV = "from-file";
}
