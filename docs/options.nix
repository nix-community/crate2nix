# Generates the option reference of the docs,
# src/content/docs/90_reference/30_options.md, from the module definitions:
# the options of `crate2nixConfig` (crate2nix/templates/nix/crate2nix/config.nix)
# and of the flake-parts module (nix/flake-module.nix).
#
# The page is checked in, so that the docs of each release have the options
# of that release. The check `docs-options-up-to-date` fails if it is out of date;
# regenerate it with docs/regenerate_options.sh. To change what an option
# says, change its description in the module, not the page.
{ lib }:
let
  configLib = import ../crate2nix/templates/nix/crate2nix/config.nix {
    inherit lib;
    # Only for the settings of the base configs: how the page shows it.
    crate2nixBuildRustCrateForPkgs = { _docs = "crate2nix's `buildRustCrate`"; };
  };

  # The settings of each base config, as a list of their locations and values.
  baseConfigSettings = lib.genAttrs configLib.baseConfigNames (name:
    let
      # The value of a definition, without `mkIf` and priorities.
      unwrap = v:
        if v._type or null == "if" then (if v.condition then unwrap v.content else null)
        else if v._type or null == "override" then unwrap v.content
        else v;
      settings = loc: v:
        let value = unwrap v; in
        if builtins.isAttrs value && !(value ? _docs) && !(value ? _type)
        then lib.concatLists (lib.mapAttrsToList (name: settings (loc ++ [ name ])) value)
        else lib.optional (value != null) { inherit loc value; };
    in
    settings [ ] (configLib.baseConfigs { format = "nix"; }).${name});

  showValue = value: if value ? _docs then value._docs else code (lib.generators.toPretty { } value);

  # What the base configs set for the option at `loc`, as list items.
  # Layer paths are relative. A whole-build setting such as skipNestedCrates
  # must not appear as a definition of crates.<key>.skipNestedCrates.
  baseConfigItems = layer: loc: lib.concatStrings (lib.mapAttrsToList
    (name: settings: lib.concatMapStrings
      (setting: "- With `baseConfig = \"${name}\"`: ${
        if setting.loc == loc then showValue setting.value
        else "${code "${showName setting} = ${lib.generators.toPretty { } setting.value}"}"}\n")
      (builtins.filter
        (setting:
          if layer then isLayer setting && lib.drop 1 setting.loc == loc
          else setting.loc == loc)
        settings))
    baseConfigSettings);

  # The options of `crate2nixConfig`.
  configOptions = (lib.evalModules {
    modules = [ configLib.optionsModule configLib.baseConfigModule ];
  }).options;

  # The options of the flake-parts module, without flake-parts: only the
  # options are evaluated, and their defaults only through `defaultText`.
  flakeModuleOptions =
    let
      perSystem = (import ../nix/flake-module.nix { }).perSystem {
        inherit lib;
        config = throw "docs/options.nix: an option default reads `config`, give it a `defaultText`";
        options = throw "docs/options.nix: an option default reads `options`, give it a `defaultText`";
        pkgs = throw "docs/options.nix: an option default reads `pkgs`, give it a `defaultText`";
      };
    in
    (lib.evalModules { modules = [{ inherit (perSystem) options; }]; }).options;

  # The documented options of `options`, by their location `loc`.
  docList = options: builtins.filter
    (option: option.visible && !option.internal && !(lib.elem "_module" option.loc))
    (lib.optionAttrSetToDocList options);

  # Those of `options` whose location starts with `prefix`, with their
  # location relative to it.
  under = prefix: options: map
    (option: option // { loc = lib.drop (builtins.length prefix) option.loc; })
    (builtins.filter (option: lib.take (builtins.length prefix) option.loc == prefix) options);

  configDocs = docList configOptions;
  # The options of a layer, those of `crates.<name>`, which has them all.
  layerDocs = under [ "crates" "<name>" ] configDocs;
  # The options that `allCrates` and the other layers without a key have.
  unkeyedLayerNames = map (option: option.loc) (under [ "allCrates" ] configDocs);

  hasPrefix = prefixes: option: lib.any (prefix: lib.take (builtins.length prefix) option.loc == prefix) prefixes;
  nestedBuildOptions = [ [ "buildPlatform" ] [ "targetPlatform" ] [ "test" ] [ "checks" ] [ "example" ] [ "bench" ] ];

  # Markdown

  # Inline code, with enough backticks for the code.
  code = text:
    let fence = if lib.hasInfix "``" text then "```" else if lib.hasInfix "`" text then "``" else "`";
    in "${fence}${lib.optionalString (fence != "`") " "}${text}${lib.optionalString (fence != "`") " "}${fence}";

  # Long text, e.g. a type, wrapped at spaces for a list item, to keep the
  # lines short. A line break in inline code reads as a space.
  wrap = text:
    let
      lines = lib.foldl'
        (lines: word:
          let last = lib.last lines; in
          if last != "" && builtins.stringLength last + 1 + builtins.stringLength word > 90
          then lines ++ [ word ]
          else lib.init lines ++ [ (if last == "" then word else "${last} ${word}") ])
        [ "" ]
        (lib.splitString " " text);
    in
    lib.concatStringsSep "\n  " lines;

  # A value from `optionAttrSetToDocList`: `literalExpression` or `literalMD`.
  # A code block is indented to be part of the list item.
  value = v:
    if v._type == "literalMD" then v.text
    else if lib.hasInfix "\n" v.text then
      "\n\n" + lib.concatMapStringsSep "\n" (line: if line == "" then "" else "  ${line}")
        ([ "```nix" ] ++ lib.splitString "\n" (lib.removeSuffix "\n" v.text) ++ [ "```" ])
    else code v.text;

  # The URLs of the docs as links to the page of the same version: the
  # docs of each version rewrite links to `/crate2nix/`, see site.nix.
  linkDocs = text: lib.concatMapStrings
    (part: if builtins.isString part then part else
    let
      path = lib.head part;
      page = lib.last (lib.filter (s: s != "") (lib.splitString "/" (lib.head (lib.splitString "#" path))));
      title = lib.replaceStrings [ "_" ] [ " " ] (lib.head (builtins.match "[0-9]*_?(.*)" page));
    in
    "[${title}](${path})")
    (builtins.split "https://nix-community\\.github\\.io(/crate2nix/[^ \n)]*[^ \n).,;:])" text);

  # The name of an option: its location with the names quoted that need it.
  showName = option: lib.concatMapStringsSep "."
    (name: if builtins.match "[A-Za-z_][A-Za-z0-9_'-]*|<.*>" name != null then name else ''"${name}"'')
    option.loc;

  # Markdown would read `<name>` outside of code as an HTML tag.
  checkDescription = name: text:
    let
      withoutCode = lib.concatStrings (builtins.filter builtins.isString
        (builtins.split "```[^`]*```|``[^`]*``|`[^`]*`" text));
    in
    if lib.hasInfix "<" withoutCode
    then throw "docs/options.nix: the description of ${name} has a `<` outside of code, which Markdown reads as HTML: ${text}"
    else text;

  # Without the line breaks that `mkEnableOption` and interpolated text
  # leave before "." or at the start of a line.
  normalize = text: lib.replaceStrings [ "\n." "\n " ] [ "." "\n" ] (lib.removeSuffix "\n" text);

  # The section of an option, named `name`.
  optionSection = { name, option, note ? "", level ? "###", layer ? false }: ''
    ${level} ${code name}

    ${checkDescription name (linkDocs (normalize (option.description or "")))}
    ${lib.optionalString (note != "") "\n${note}\n"}
    - Type: ${wrap (code option.type)}
  '' + lib.optionalString (option ? default) (field "Default" option.default)
  + baseConfigItems layer option.loc
  + lib.optionalString (option ? example) (field "Example" option.example)
  + lib.optionalString (option.readOnly or false) ''
    - Read-only
  '';

  field = label: v:
    let text = value v;
    in "- ${label}:${if lib.hasPrefix "\n" text then text else " ${text}"}\n";

  sections = options: lib.concatMapStringsSep "\n"
    (option: optionSection { name = showName option; inherit option; })
    options;

  # Sections for the options of a layer, with a note on those that only
  # `crates.<key>` has.
  layerSections = options: lib.concatMapStringsSep "\n"
    (option: optionSection {
      layer = true;
      name = lib.optionalString (!lib.elem option.loc unkeyedLayerNames) "crates.<key>." + showName option;
      inherit option;
      note = lib.optionalString (!lib.elem option.loc unkeyedLayerNames)
        "Only in `crates.<key>`, not in `allCrates`, `localCrates` and `dependencyCrates`.";
    })
    options;

  topLevel = builtins.filter (option: builtins.length option.loc == 1) configDocs;
  layerNames = [ "allCrates" "localCrates" "dependencyCrates" "crates" ];
  isLayer = option: lib.elem (lib.head option.loc) layerNames;
  toolchainDocs = builtins.filter (option: lib.head option.loc == "toolchain") configDocs;
  rustProjectDocs = builtins.filter (option: lib.head option.loc == "rustProject") configDocs;

  buildDocs = builtins.filter (option: !hasPrefix nestedBuildOptions option) layerDocs;
  testDocs = builtins.filter (hasPrefix [ [ "test" ] ]) layerDocs;
  # The run options under `test.run."*"` stand for those of each target.
  runDocs = builtins.filter (option: option.loc != [ ]) (under [ "test" "run" "*" ] testDocs);
  testOtherDocs = builtins.filter
    (option: !(hasPrefix [ [ "test" "build" ] ] option)
      && !(lib.take 3 option.loc == [ "test" "run" "*" ] && builtins.length option.loc > 3)
      && !(builtins.length option.loc > 4 && lib.take 2 option.loc == [ "test" "run" ]))
    testDocs;
  checkDocs = builtins.filter (hasPrefix [ [ "checks" ] ]) layerDocs;
  targetDocs = builtins.filter
    (option: hasPrefix [ [ "example" ] [ "bench" ] ] option
      && !(hasPrefix [ [ "example" "build" ] [ "bench" "build" ] ] option))
    layerDocs;
in
''
  ---
  title: crate2nixConfig option reference
  description: All options of crate2nixConfig and of the flake-parts module, generated from their definitions.
  editUrl: false
  ---

  <!-- Generated by docs/options.nix from the option definitions, don't edit:
       change the descriptions in the modules and run docs/regenerate_options.sh. -->

  This page lists the options of `crate2nixConfig`, the modules in `crate2nix-config.nix`
  and in the `crate2nixConfig` argument of `Cargo.nix`, and of the
  [flake-parts module](#flake-parts-module), generated from their definitions.
  [Configuring crates](/crate2nix/30_building/20_crate2nix_config/) explains how to use
  them, and how the settings of several layers and modules merge.

  The options of `crate2nixConfig` that are also arguments of `Cargo.nix`
  (`rootFeatures`, `targetFeatures`, `extraTargetFlags`, `buildRustCrateForPkgs` and
  `defaultCrateOverrides`) take the argument if it is passed, which beats the modules.

  ## Settings of the whole build

  ${lib.concatMapStringsSep "\n" (option: optionSection {
    name = showName option;
    inherit option;
    note = lib.optionalString (option.loc == [ "baseConfig" ]) (lib.concatStrings (lib.mapAttrsToList
      (name: settings: "The settings of ${code ''"${name}"''}, which modules can change:\n\n"
        + lib.concatMapStringsSep "\n" (setting: "- ${code (showName setting)}: ${showValue setting.value}") settings)
      baseConfigSettings));
  }) (builtins.filter (option: !isLayer option) topLevel)}
  ## Toolchain

  ${sections toolchainDocs}
  ## rust-analyzer

  Options of `rustProjectJson`, see
  [rust-analyzer](/crate2nix/30_building/70_rust_analyzer/).

  ${sections rustProjectDocs}
  ## Layers

  The layers configure crates. A crate gets the settings of all layers that apply to it,
  see [Merging](/crate2nix/90_reference/40_crate2nix_config_semantics/#merging).

  ${lib.concatMapStringsSep "\n" (option: optionSection {
    name = showName option;
    inherit option;
    note = "The options of ${if option.loc == [ "crates" ] then "each crate key" else "the layer"} are the [settings of a layer](#settings-of-a-layer).";
  }) (builtins.filter isLayer topLevel)}
  ## Settings of a layer

  The options of each layer, e.g. `allCrates.extraRustcOpts` or
  `crates.openssl-sys.buildInputs`. They change how a crate is built.

  ${layerSections buildDocs}
  ### `buildPlatform`

  The settings above (except those that only `crates.<key>` has), for the crate where it
  is built to run during the build: as a build dependency, a proc-macro or a dependency of
  one of them. Merged with the settings for both roles, e.g.
  `crates.openssl-sys.buildPlatform.buildInputs`.

  ### `targetPlatform`

  The settings above (except those that only `crates.<key>` has), for the crate where it
  is built for the target, i.e. not to run during the build: the counterpart of
  `buildPlatform`.

  ## Tests

  Options of a layer, for the tests of its crates, see
  [Tests](/crate2nix/37_testing/20_tests/).

  ### `test.build`

  The settings of a layer (except those that only `crates.<key>` has), for compiling the
  crate in the test graph only (the test builds of `runTests` and `testBuildOnly`, and the
  checks `tests` and `doctests`), never for `build`. Merged with the other settings; no
  `buildPlatform` or `targetPlatform` of its own.

  ${layerSections testOtherDocs}
  ### Run options

  The options of `test.run."*"`, `test.run.<kind>."*"` and `test.run.<kind>.<target>`.
  Where several apply to a test target, the more specific one wins (`enable`, the
  variables of `env`) or comes last (`flags`, `inputs`, `preRun`, `postRun`).

  ${lib.concatMapStringsSep "\n" (option: optionSection {
    name = "test.run.<…>.${showName option}";
    inherit option;
    level = "####";
  }) runDocs}
  ## Examples and benchmarks

  Options of a layer, for the examples and benchmarks of the workspace members among its
  crates, see [Examples and benchmarks](/crate2nix/37_testing/40_examples_and_benches/).

  ### `example.build`, `bench.build`

  The settings of a layer (except those that only `crates.<key>` has), for compiling the
  member's examples (`examplesBuild` and the `examples` check) or benchmarks
  (`benchesBuild` and the `benches` check) only, never for `build` or the tests. Merged
  with the other settings; `test.build` doesn't apply. No `buildPlatform` or
  `targetPlatform` of their own.

  ${layerSections targetDocs}
  ## Checks

  Options of a layer, for the checks of the workspace members among its crates, see
  [Checks](/crate2nix/37_testing/10_checks/). `checks.<name>` with another name is a
  check of your own, with the options `enable` and `check`, see
  [Your own checks](/crate2nix/37_testing/10_checks/#your-own-checks).

  ${layerSections checkDocs}
  ## flake-parts module

  The options of `crate2nix.flakeModules.default`, under `perSystem`, see
  [With flake-parts](/crate2nix/30_building/30_flakes/#with-flake-parts).

  ${lib.concatMapStringsSep "\n" (option: optionSection {
    name = showName option;
    inherit option;
    note = lib.optionalString (option.loc == [ "crate2nix" "config" ])
      "Its options are those of `crate2nixConfig` on this page.";
  }) (docList flakeModuleOptions)}''
