# A Cargo.nix generated with `--base-config 0.16 --no-crate2nix-lib-default`
# (see tests.nix) has no store path in it: it always needs crate2nix's
# library passed.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  tools = pkgs.callPackage ../../tools.nix { };
  cargoNix = pkgs.callPackage generatedCargoNix { crate2nixLib = tools; };
  withoutLib = pkgs.callPackage generatedCargoNix { };
in
assert !(builtins.tryEval withoutLib.crate2nixConfig.baseConfig).success;
# A library with another interface version is an error.
assert !(builtins.tryEval (pkgs.callPackage generatedCargoNix {
  crate2nixLib.crate2nixConfigLib = tools.crate2nixConfigLib { inherit (pkgs) lib; } // { interfaceVersion = 0; };
}).crate2nixConfig.baseConfig).success;
# (`builtins.split` rather than `lib.hasInfix`, which overflows the stack on
# a file this size.)
assert builtins.length (builtins.split "crate2nix-config-lib[.]nix" (builtins.readFile "${generatedCargoNix}/crate/Cargo-generated.nix")) == 1;
assert cargoNix.crate2nixConfig.baseConfig == "0.16";
cargoNix.rootCrate.build
