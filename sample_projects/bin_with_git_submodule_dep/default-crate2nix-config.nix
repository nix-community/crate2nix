# Like default.nix, with the recommended crate2nixConfig instead of
# `defaultCrateOverrides`: inputs and variables as settings that add to the
# crate's, the source through the escape hatch.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
(pkgs.callPackage generatedCargoNix {
  crate2nixConfig = { pkgs, ... }: {
    crates.librocksdb-sys = {
      buildInputs = [ pkgs.clang pkgs.rocksdb ];
      env = {
        LIBCLANG_PATH = "${pkgs.clang.cc.lib}/lib";
        ROCKSDB_LIB_DIR = "${pkgs.rocksdb}/lib/";
      };
      overrideBuildRustCrateArgs = attrs: { src = attrs.src + "/librocksdb-sys"; };
    };
  };
}).rootCrate.build
