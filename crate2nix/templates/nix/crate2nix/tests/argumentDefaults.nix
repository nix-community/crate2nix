# The `defaultText`s of the options for the whole build
# (`argumentOptions` of config.nix), which the docs' option reference shows,
# against the defaults that they really have: in a generated Cargo.nix, its
# arguments' defaults (Cargo.nix.tera) and `crate2nixConfigArguments`
# (cargo-nix.nix); in JSON mode, those of lib/build-from-json.nix. These
# options have no `default` of their own.
#
# The Cargo.nix is crate2nix's own, which is checked in: a changed default
# in Cargo.nix.tera shows here after ./regenerate_cargo_nix.sh (which
# run_tests.sh checks).
{ pkgs, lib, crate2nix }:
let
  configLib = import ../config.nix { inherit lib; };
  inherit (configLib) argumentOptions;

  # crate2nix's own Cargo.nix, generated from the templates with the
  # library of this tree, without a crate2nix-config.nix: its config holds
  # the defaults.
  cargoNixFile = ../../../../Cargo.nix;
  cargoNix = import cargoNixFile { inherit pkgs; crate2nixConfigFile = null; };

  # JSON mode, also without modules.
  jsonModeFile = ../../../../../lib/build-from-json.nix;
  jsonMode = import jsonModeFile {
    inherit pkgs lib;
    src = ../../../../../sample_projects/nested_crates;
    resolvedJson = ../../../../../sample_projects/nested_crates/Cargo.json;
    crate2nixConfigFile = null;
  };

  # The options whose defaults can't be compared as values, with the
  # reason. Their `defaultText`s aren't compared with the defaults.
  exempt = {
    resolverVersion = "read from Cargo.toml (`resolver`, else implied by the edition)";
    localCratesSrc = "a function of the location of Cargo.nix";
    buildRustCrateForPkgs = "a function; its `defaultText` is checked against the source of the argument instead";
    defaultCrateOverrides = "an attribute of `pkgs`; its `defaultText` is checked against the source of the argument instead";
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

  # What is wrong with the `defaultText` of the option `name`, as a list of
  # messages, in `mode` with the evaluated config `config`.
  mismatch = mode: config: name: option:
    let
      text = option.defaultText;
      actual = config.${name};
    in
    if !(option ? defaultText) then
      [ "${name}: no defaultText" ]
    # (Reading an option without a definition throws.)
    else if !(builtins.tryEval (builtins.seq actual true)).success then
      [ "${name}: no default in ${mode}" ]
    else if exempt ? ${name} then
      [ ]
    else if text._type or null != "literalExpression" then
      [ "${name}: defaultText isn't a literalExpression; exempt it if its default can't be written as one" ]
    else if normalize text.text != show actual then
      [ "${name}: defaultText ${text.text}, but the default in ${mode} is ${show actual}" ]
    else
      [ ];

  mismatches = mode: config:
    lib.concatLists (lib.mapAttrsToList (mismatch mode config) argumentOptions);

  # The options that are arguments of the function in `file`, whose
  # `literalExpression` `defaultText` isn't their default in `sourceFile`
  # (`name ? default`), the source of `file`, or its template.
  sourceMismatches = { file, sourceFile ? file }:
    let
      source = builtins.readFile sourceFile;
      arguments = builtins.functionArgs (import file);
      isDefault = name: text:
        # (After a space, so that a longer name ending in `name` doesn't count.)
        lib.hasInfix " ${name} ? ${text}," source || lib.hasInfix " ${name} ? ${text}\n" source;
    in
    lib.concatLists (lib.mapAttrsToList
      (name: option:
        lib.optional
          (arguments ? ${name}
            && option.defaultText._type or null == "literalExpression"
            && !(isDefault name option.defaultText.text))
          "${name}: defaultText ${option.defaultText.text}, but not `${name} ? ${option.defaultText.text}` in ${baseNameOf sourceFile}")
      argumentOptions);
in
{
  # Every `defaultText` that can be compared is the default of a generated
  # Cargo.nix.
  testArgumentDefaultTexts = {
    expr = mismatches "Cargo.nix" cargoNix.crate2nixConfig;
    expected = [ ];
  };

  # ... and of JSON mode.
  testArgumentDefaultTextsJsonMode = {
    expr = mismatches "JSON mode" jsonMode.crate2nixConfig;
    expected = [ ];
  };

  # The `defaultText`s of the arguments are their defaults in the source of
  # Cargo.nix.tera and of JSON mode, also those of the exempt options.
  testArgumentDefaultTextsInSource = {
    expr =
      sourceMismatches { file = cargoNixFile; sourceFile = ../../../Cargo.nix.tera; }
      ++ sourceMismatches { file = jsonModeFile; };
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
