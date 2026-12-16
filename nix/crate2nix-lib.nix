# crate2nix's Nix library in the store, without its tests: the directory with
# `lib.nix`, which a `Cargo.nix` that doesn't embed the library
# (`--no-embed-lib`) takes as `crate2nixLib.cargoNixLib`. A crate2nix built
# with Nix gets its path as `CRATE2NIX_LIB` and writes it into such a
# `Cargo.nix` as the default.
#
# With crate2nix's `buildRustCrate`, which lib.nix imports, at the same
# relative path as in the repository.
let
  root = ../.;
  lib = "crate2nix/templates/nix/crate2nix";
  fork = "nix/build-rust-crate";
  isIn = dir: path: path == dir || builtins.substring 0 (builtins.stringLength dir + 1) path == "${dir}/";
  source = builtins.path {
    path = root;
    name = "crate2nix-lib";
    filter = path: _type:
      let
        relative = builtins.substring (builtins.stringLength (toString root) + 1) (-1) path;
      in
      # The parent directories.
      isIn relative lib
      || isIn relative fork
      || (isIn lib relative && !(isIn "${lib}/tests" relative))
      || relative == "${fork}/default.nix"
      || relative == "${fork}/upstream.json"
      || relative == "${fork}/COPYING"
      || (isIn "${fork}/vendored" relative && !(isIn "${fork}/vendored/test" relative));
  };
in
"${source}/${lib}"
