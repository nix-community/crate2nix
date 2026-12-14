# crate2nix's Nix library in the store, without its tests: the directory with
# `lib.nix`, which a `Cargo.nix` that doesn't embed the library
# (`--no-embed-lib`) takes as `crate2nixLib.cargoNixLib`. A crate2nix built
# with Nix gets its path as `CRATE2NIX_LIB` and writes it into such a
# `Cargo.nix` as the default.
builtins.path {
  path = ../crate2nix/templates/nix/crate2nix;
  name = "crate2nix-lib";
  filter = path: type: !(type == "directory" && baseNameOf path == "tests");
}
