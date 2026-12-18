# The `defaultText`s of the options for the whole build
# (`argumentOptions` of config.nix), which the docs' option reference shows,
# against the defaults that a generated Cargo.nix really gives them: its
# arguments' defaults (Cargo.nix.tera) and `crate2nixConfigArguments`
# (cargo-nix.nix). These options have no `default` of their own.
{ pkgs, lib, crate2nix }:
let
  configLib = import ../config.nix { inherit lib; };
  inherit (configLib) argumentOptions;

  # crate2nix's own Cargo.nix, generated from the templates with the
  # library of this tree, without a crate2nix-config.nix: its config holds
  # the defaults.
  cargoNixFile = ../../../../Cargo.nix;
  cargoNix = import cargoNixFile { inherit pkgs; crate2nixConfigFile = null; };
  defaults = cargoNix.crate2nixConfig;

  # Options whose default can't be written as a value, so that their
  # `defaultText` describes it instead and isn't compared:
  exempt = {
    # Read from Cargo.toml (`resolver`, else implied by the edition).
    resolverVersion = "differs between workspaces";
    # A function of the location of Cargo.nix.
    localCratesSrc = "a function";
    # `pkgs: pkgs.buildRustCrate`, a function.
    buildRustCrateForPkgs = "a function";
    # `pkgs.defaultCrateOverrides`, an expression of the package set.
    defaultCrateOverrides = "depends on pkgs";
  };

  # The arguments of Cargo.nix that aren't options.
  nonOptionArguments = [
    "nixpkgs"
    "pkgs"
    "fetchurl"
    "lib"
    "stdenv"
    "strictDeprecation"
    "release" # deprecated, decides `cargoProfile` if that is null
    "crate2nixConfig"
    "crate2nixConfigFile"
    "crate2nixLib" # only if Cargo.nix doesn't embed the library
  ];

  # A value as a `literalExpression` writes it, on one line: `[ "default" ]`,
  # `{ }`, `null`, ... (Parsing the `defaultText` instead would need
  # `builtins.toFile`, which `nix-instantiate --eval` can't write.)
  show = lib.generators.toPretty { multiline = false; };
  # `text` with each run of whitespace as one space, e.g. for a
  # `defaultText` over several lines.
  normalize = text: lib.concatStringsSep " "
    (builtins.filter (s: builtins.isString s && s != "") (builtins.split "[[:space:]]+" text));

  mismatch = name: option:
    let
      text = option.defaultText;
      actual = defaults.${name};
    in
    if !(option ? defaultText) then
      [ "${name}: no defaultText" ]
    else if exempt ? ${name} then
    # Still needs a default, i.e. a definition in Cargo.nix.
      builtins.seq actual [ ]
    else if text._type or null != "literalExpression" then
      [ "${name}: defaultText isn't a literalExpression; exempt it if its default can't be written as a value" ]
    else if normalize text.text != show actual then
      [ "${name}: defaultText ${text.text}, but the default is ${show actual}" ]
    else
      [ ];
in
{
  # Every `defaultText` that can be evaluated is the default.
  testArgumentDefaultTexts = {
    expr = lib.concatLists (lib.mapAttrsToList mismatch argumentOptions);
    expected = [ ];
  };

  # The exemptions are options.
  testExemptAreOptions = {
    expr = builtins.filter (name: !(argumentOptions ? ${name})) (builtins.attrNames exempt);
    expected = [ ];
  };

  # Every argument of Cargo.nix is an option of the same name, or in
  # `nonOptionArguments`.
  testCargoNixArgumentsAreOptions = {
    expr = builtins.filter
      (name: !(argumentOptions ? ${name}) && !(lib.elem name nonOptionArguments))
      (builtins.attrNames (builtins.functionArgs (import cargoNixFile)));
    expected = [ ];
  };
}
