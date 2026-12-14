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
    crate2nixConfig.baseConfig = "0.16-workspace";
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
      crate2nixConfig.baseConfig = "0.16-workspace";
    };
  generated = builtins.readFile "${generatedCargoNix}/crate/Cargo-generated.nix";
in
assert cargoNix.crate2nixConfig.baseConfig == "0.16-workspace";
assert cargoNix.crate2nixConfig.featureUnification == "workspace";
assert withoutLibBuild.success && withoutLibBuild.value == (pkgs.callPackage generatedCargoNix { crate2nixLib = tools; }).rootCrate.build.drvPath;
# Both with the same sources: the generated files may be in different places.
let
  sameSources = { baseConfig = "0.16-workspace"; localCratesSrc = path: ./. + path; };
in
assert (cargoNix.override { crate2nixConfig = sameSources; }).rootCrate.build.drvPath
  == (embedded.override { crate2nixConfig = sameSources; }).rootCrate.build.drvPath;
assert builtins.attrNames cargoNix.internal == builtins.attrNames embedded.internal;
# None of the library is in the file. (`builtins.split` rather than
# `lib.hasInfix`, which overflows the stack on a file this size.)
assert builtins.length (builtins.split "buildRustCrateWithFeatures =" generated) == 1;
cargoNix.rootCrate.build
