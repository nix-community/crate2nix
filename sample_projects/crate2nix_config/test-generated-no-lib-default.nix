# A Cargo.nix generated with `--no-embed-lib --no-crate2nix-lib-default`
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
assert !(builtins.tryEval withoutLib.rootCrate.build.drvPath).success;
# A library with another interface version is an error.
assert !(builtins.tryEval (pkgs.callPackage generatedCargoNix {
  crate2nixLib.cargoNixLib = tools.cargoNixLib // { interfaceVersion = 0; };
}).rootCrate.build.drvPath).success;
# (`builtins.split` rather than `lib.hasInfix`, which overflows the stack on
# a file this size.)
assert builtins.length (builtins.split "-crate2nix-lib/lib[.]nix" (builtins.readFile "${generatedCargoNix}/crate/Cargo-generated.nix")) == 1;
assert cargoNix.crate2nixConfig.baseConfig == null;
cargoNix.rootCrate.build
