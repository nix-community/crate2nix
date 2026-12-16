# crate2nix's Nix library in the store, without its tests: the directory with
# `lib.nix`, which a `Cargo.nix` that doesn't embed the library
# (`--no-embed-lib`) takes as `crate2nixLib.cargoNixLib`. A crate2nix built
# with Nix gets its path as `CRATE2NIX_LIB` and writes it into such a
# `Cargo.nix` as the default.
#
# With crate2nix's `buildRustCrate`, which lib.nix imports, at the same
# relative path as in the repository.
let
  lib = "crate2nix/templates/nix/crate2nix";
  fork = "nix/build-rust-crate";
  directories = [
    "crate2nix"
    "crate2nix/templates"
    "crate2nix/templates/nix"
    lib
    "nix"
    fork
    "${fork}/vendored"
  ];
  # Compares the ends of the paths: the filter gets paths with symlinks
  # resolved, so they don't always start with `toString ../.`.
  endsWith = suffix: path:
    let
      start = builtins.stringLength path - builtins.stringLength suffix;
    in
    start >= 0 && builtins.substring start (-1) path == suffix;
  source = builtins.path {
    path = ../.;
    name = "crate2nix-lib";
    filter = path: type:
      if type == "directory"
      then builtins.any (directory: endsWith "/${directory}" path) directories
      else
        endsWith "/${lib}" (dirOf path)
        || endsWith "/${fork}/vendored" (dirOf path)
        || builtins.any (file: endsWith "/${fork}/${file}" path) [ "default.nix" "upstream.json" "COPYING" ];
  };
in
assert builtins.pathExists "${source}/${lib}/lib.nix";
assert builtins.pathExists "${source}/${fork}/vendored/default.nix";
"${source}/${lib}"
