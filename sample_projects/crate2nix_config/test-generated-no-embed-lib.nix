# A Cargo.nix generated with `--no-embed-lib` (see tests.nix) takes
# crate2nix's library rather than embedding it, and builds the same as one
# that embeds it.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  tools = pkgs.callPackage ../../tools.nix { };
  cargoNix = pkgs.callPackage generatedCargoNix {
    crate2nixLib = tools;
    crate2nixConfig.baseConfig = "0.16";
  };
  # Without it, the library of the (Nix-built) crate2nix that generated the
  # file, from the store: here the file was generated during the build, so
  # the library is in the store, and the test is evaluated impurely, so it
  # may read it. (Where the evaluation may not read it, the error explains
  # what to pass.)
  withoutLib = pkgs.callPackage generatedCargoNix { };
  withoutLibBuild = builtins.tryEval withoutLib.rootCrate.build.drvPath;
  # The same Cargo.nix with the library embedded.
  embedded = pkgs.callPackage
    (tools.generatedCargoNix {
      name = "crate2nix_config";
      src = ./.;
    })
    {
      crate2nixConfig.baseConfig = "0.16";
    };
  generated = builtins.readFile "${generatedCargoNix}/crate/Cargo-generated.nix";
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16";
assert cargoNix.crate2nixConfig.featureUnification == "workspace";
# The base config "0.16" uses crate2nix's buildRustCrate. Modules and
# arguments win, and without base config it is nixpkgs'.
let
  nixpkgsBuilder = pkgs: pkgs.buildRustCrate;
  usesCrate2nixs = cargoNix: (cargoNix.rootCrate.build.crate2nix.builder or null) == "crate2nix";
in
assert usesCrate2nixs cargoNix;
assert !(usesCrate2nixs withoutLib);
# The library in the store has all of crate2nix's buildRustCrate.
assert (pkgs.callPackage generatedCargoNix { crate2nixConfig.baseConfig = "0.16"; }).rootCrate.build.drvPath
  == cargoNix.rootCrate.build.drvPath;
assert !(usesCrate2nixs (cargoNix.override { buildRustCrateForPkgs = nixpkgsBuilder; }));
assert !(usesCrate2nixs (cargoNix.override {
  crate2nixConfig = { baseConfig = "0.16"; buildRustCrateForPkgs = nixpkgsBuilder; };
}));
assert withoutLibBuild.success && withoutLibBuild.value == (pkgs.callPackage generatedCargoNix { crate2nixLib = tools; }).rootCrate.build.drvPath;
# Both with the same sources: the generated files may be in different places.
# And with the same buildRustCrate: an embedded library doesn't have crate2nix's.
let
  sameSources = {
    baseConfig = "0.16";
    localCratesSrc = path: ./. + path;
    inherit (tools) buildRustCrateForPkgs;
  };
in
assert (cargoNix.override { crate2nixConfig = sameSources; }).rootCrate.build.drvPath
  == (embedded.override { crate2nixConfig = sameSources; }).rootCrate.build.drvPath;
assert builtins.attrNames cargoNix.internal == builtins.attrNames embedded.internal;
# None of the library is in the file. (`builtins.split` rather than
# `lib.hasInfix`, which overflows the stack on a file this size.)
assert builtins.length (builtins.split "buildRustCrateWithFeatures =" generated) == 1;
cargoNix.rootCrate.build
