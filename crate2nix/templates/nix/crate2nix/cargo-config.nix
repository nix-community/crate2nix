# Reads cargo's `.cargo/config.toml` and turns the settings that affect how
# crates are built into `buildRustCrate` arguments.
#
# The generated Cargo.nix includes this file as `internal.dotCargoConfigLib`,
# lib/build-from-json.nix imports it. See
# https://nix-community.github.io/crate2nix/32_configuring/70_cargo_config/
{ lib }:
rec {
  /*
    The `.cargo/config.toml` files in `dirs` (innermost first, e.g. the
    workspace root and then its parents), as `{ path; settings; }`,
    outermost first, the order in which they are merged.

    Like cargo, the legacy `.cargo/config` wins over `.cargo/config.toml`
    in the same directory. Only the directories of `sourceDirs dirs` are
    read.
  */
  readConfigFiles =
    dirs:
    let
      fileIn =
        dir:
        let
          legacy = dir + "/.cargo/config";
          toml = dir + "/.cargo/config.toml";
        in
        if builtins.pathExists legacy then
          legacy
        else if builtins.pathExists toml then
          toml
        else
          null;
      files = builtins.filter (file: file != null) (map fileIn (sourceDirs dirs));
    in
    lib.reverseList (
      map (path: rec {
        inherit path;
        text = builtins.readFile path;
        settings = builtins.fromTOML text;
      }) files
    );

  /*
    The directories of `dirs` (innermost first, each a parent of the one
    before) that are part of the same source as the first one.

    `Cargo.nix` lists the parents of the workspace root, up to the root of
    the git repository it was generated in, as paths relative to itself.
    When it is evaluated from a store copy of only part of that repository
    (e.g. a `path:` flake, or a sub-repository published out of a
    monorepo), some of them are the store directory and the directories
    above it. They are not part of the source, and Nix refuses to look up
    `/nix/store/.cargo`, which is not a valid store path. So when the first
    directory is in the store, only the directories within its store path
    are kept.
  */
  sourceDirs =
    dirs:
    let
      # Plain string prefixes: Nix has no function for the store path that
      # contains a path, and `dirs` may also hold strings (`lib.path` only
      # takes paths).
      inStore = dir: lib.hasPrefix "${builtins.storeDir}/" (toString dir);
    in
    if dirs != [ ] && inStore (builtins.head dirs) then builtins.filter inStore dirs else dirs;

  /*
    Merges the settings `inner` of a config file into those of a file in a
    parent directory, `outer`, like cargo: tables are merged, arrays
    concatenated (with the values of `inner` last), other values of `inner`
    win.
  */
  mergeSettings =
    outer: inner:
    if builtins.isAttrs outer && builtins.isAttrs inner then
      outer
      // builtins.mapAttrs (
        name: value: if outer ? ${name} then mergeSettings outer.${name} value else value
      ) inner
    else if builtins.isList outer && builtins.isList inner then
      outer ++ inner
    else
      inner;

  # The merged settings of `files` (from `readConfigFiles`).
  mergeFiles = files: lib.foldl' (merged: file: mergeSettings merged file.settings) { } files;

  # `target.<key>` as written in a config file.
  showKey = key: if lib.hasPrefix "cfg(" key then "'${key}'" else key;

  # The `[target.<triple>]` and `[target.'cfg(...)']` tables of `settings`.
  targetTables = settings: lib.filterAttrs (_key: builtins.isAttrs) (tableOf "target" settings);

  # The table `name` of `settings`, `{ }` if missing; an error if it is no table.
  tableOf =
    name: settings:
    let
      value = settings.${name} or { };
    in
    if builtins.isAttrs value then
      value
    else
      throw "crate2nix: .cargo/config.toml: ${name} must be a table, got: ${builtins.toJSON value}";

  /*
    A list of flags from a config value that is an array of strings or a
    string of flags separated by whitespace, as cargo accepts for
    `rustflags`. `name` names the setting in errors.
  */
  flagList =
    name: value:
    if builtins.isList value && builtins.all builtins.isString value then
      value
    else if builtins.isString value then
      builtins.filter (flag: builtins.isString flag && flag != "") (builtins.split "[[:space:]]+" value)
    else
      throw "crate2nix: .cargo/config.toml: ${name} must be an array of strings or a string, got: ${builtins.toJSON value}";

  /*
    The rustflags that cargo passes to rustc for the target `triple`:
    `target.<triple>.rustflags` and the `rustflags` of all
    `target.'cfg(...)'` tables for which `matchesCfg "cfg(...)"` is true (in
    the order of their keys), or `build.rustflags` if there are none.
  */
  rustflags =
    {
      settings,
      triple,
      matchesCfg,
    }:
    let
      targets = targetTables settings;
      tripleFlags = lib.optionals (targets ? ${triple}.rustflags) (
        flagList "target.${triple}.rustflags" targets.${triple}.rustflags
      );
      matchingCfgKeys = builtins.filter (
        key: lib.hasPrefix "cfg(" key && targets.${key} ? rustflags && matchesCfg key
      ) (builtins.attrNames targets);
      cfgFlags = lib.concatMap (
        key: flagList "target.'${key}'.rustflags" targets.${key}.rustflags
      ) matchingCfgKeys;
      targetFlags = tripleFlags ++ cfgFlags;
    in
    if targetFlags != [ ] then
      targetFlags
    else
      lib.optionals (tableOf "build" settings ? rustflags) (
        flagList "build.rustflags" settings.build.rustflags
      );

  /*
    The rustdocflags that cargo passes to rustdoc for the target `triple`
    (for the docs and the documentation tests): `target.<triple>.rustdocflags`,
    or `build.rustdocflags` if there are none. Unlike `rustflags`, cargo has
    no `target.'cfg(...)'.rustdocflags`.
  */
  rustdocflags =
    { settings, triple }:
    let
      targets = targetTables settings;
    in
    if targets ? ${triple}.rustdocflags then
      flagList "target.${triple}.rustdocflags" targets.${triple}.rustdocflags
    else
      lib.optionals (tableOf "build" settings ? rustdocflags) (
        flagList "build.rustdocflags" settings.build.rustdocflags
      );

  /*
    Escapes a rustc flag for `buildRustCrate`, which pastes the flags into its
    shell scripts, inside double quotes for the crate itself and without
    quotes for its build script: a backslash before `\`, `"`, `$` and a
    backtick makes them reach rustc unchanged in both. Flags with whitespace
    or `'` cannot be passed through.
  */
  escapeRustflag =
    flag:
    # Other characters, e.g. whitespace, `'`, `(`, `;`, `*` or `~`, would be
    # interpreted by the shell.
    if
      builtins.match ''[A-Za-z0-9_.,:=+/@%^"$`-]*'' (lib.replaceStrings [ "\\" ] [ "" ] flag) == null
    then
      throw "crate2nix: .cargo/config.toml: the rustflag ${builtins.toJSON flag} contains characters that buildRustCrate cannot pass to rustc through its shell scripts (only letters, digits and _ . , : = + / @ % ^ - \" $ ` \\ are supported)."
    else
      lib.escape [ "\\" "\"" "$" "`" ] flag;

  /*
    The variables of the `[env]` table of `settings`, as
    `{ vars = { <name> = { value; force; }; }; warnings = [ ... ]; }`.
    Entries with `relative = true` are skipped with a warning: there is no
    stable absolute path to resolve them against.
  */
  env =
    settings:
    let
      entries = tableOf "env" settings;
      entry =
        name: value:
        let
          isTable = builtins.isAttrs value;
          relative = isTable && (value.relative or false) == true;
          force = isTable && (value.force or false) == true;
        in
        if builtins.match "[A-Za-z_][A-Za-z0-9_]*" name == null then
          { warning = "[env] ${name}: not a valid name for an environment variable, skipped."; }
        else if builtins.isString value then
          {
            var = {
              inherit value;
              force = false;
            };
          }
        else if isTable && builtins.isString (value.value or null) && !relative then
          {
            var = {
              inherit (value) value;
              inherit force;
            };
          }
        else if relative then
          { warning = "[env] ${name}: `relative = true` is not supported by crate2nix, skipped."; }
        else
          { warning = "[env] ${name}: expected a string or a table with a string `value`, skipped."; };
      results = builtins.mapAttrs entry entries;
    in
    {
      vars = builtins.mapAttrs (_: result: result.var) (
        lib.filterAttrs (_: result: result ? var) results
      );
      warnings = lib.mapAttrsToList (_: result: result.warning) (
        lib.filterAttrs (_: result: result ? warning) results
      );
    };

  /*
    A shell function, registered as a pre-configure hook, that exports the
    `vars` from `env`: unless the variable is already set, or always with
    `force`, as cargo does.
  */
  envHookScript =
    vars:
    let
      export =
        name:
        { value, force }:
        if force then
          "  export ${name}=${lib.escapeShellArg value}"
        else
          "  if [ -z \"\${${name}+x}\" ]; then export ${name}=${lib.escapeShellArg value}; fi";
    in
    ''
      crate2nixSetCargoConfigEnv() {
      ${lib.concatStringsSep "\n" (lib.mapAttrsToList export vars)}
      }
      preConfigureHooks+=(crate2nixSetCargoConfigEnv)
    '';

  /*
    Warnings for the settings in `settings` that have no effect on
    crate2nix builds. `appliesProfiles` tells whether `[profile.*]` is
    applied (by the generated Cargo.nix, not by JSON mode).
  */
  ignoredSettingsWarnings =
    {
      appliesProfiles ? false,
    }:
    settings:
    let
      build = tableOf "build" settings;
      targets = targetTables settings;
      appliedTargetKeys = [ "rustflags" ];
      # Of target triples only, see `rustdocflags`.
      isAppliedTargetSetting =
        key: setting:
        builtins.elem setting appliedTargetKeys
        || (setting == "rustdocflags" && !(lib.hasPrefix "cfg(" key));
      unsupported = [
        "linker"
        "runner"
      ];
      targetWarnings =
        key:
        let
          table = targets.${key};
          name = setting: "target.${showKey key}.${setting}";
        in
        map (
          setting:
          if builtins.elem setting unsupported then
            "${name setting} has no effect: the linker and runner come from the stdenv."
          else if setting == "rustdocflags" then
            "${name setting} has no effect: cargo applies rustdocflags only from `target.<triple>` and `build`."
          else
            "${name setting}: overrides of build scripts have no effect, use crate overrides instead."
        ) (builtins.filter (setting: !(isAppliedTargetSetting key setting)) (builtins.attrNames table));
      ignoredBuildKeys = builtins.filter (key: build ? ${key}) [
        "jobs"
        "target-dir"
        "incremental"
      ];
      ignoredTables = builtins.filter (key: settings ? ${key}) [
        "alias"
        "term"
        "http"
        "install"
      ];
    in
    lib.optional (
      build ? target
    ) "build.target has no effect: use nixpkgs' cross-compilation (crossSystem, pkgsCross) instead."
    ++ map (key: "build.${key} has no effect on crate2nix builds.") ignoredBuildKeys
    ++ map (key: "[${key}] has no effect on crate2nix builds.") ignoredTables
    ++ lib.optional (
      !appliesProfiles && settings ? profile
    ) "[profile.*] is not applied by crate2nix here."
    ++ lib.concatMap targetWarnings (builtins.attrNames targets);

  /*
    Resolves the `dotCargoConfig` option of crate2nixConfig:

    * `null`: nothing is applied; a warning tells if the config files in
      `dirs` (see `readConfigFiles`) have settings that crate2nix would apply.
    * `true`: the merged config files in `dirs` are applied.
    * `false`: nothing is applied, without warning.
    * an attribute set: these settings are applied.

    `appliesProfiles` tells whether the caller applies `[profile.*]`.

    Returns `{ settings; env; warnings; }`, with `env` as returned by `env`
    and the warnings as messages, to be shown when the settings are used.
  */
  resolve =
    {
      dotCargoConfig,
      dirs,
      appliesProfiles ? false,
    }:
    let
      prefix = "crate2nix: .cargo/config.toml: ";
      files = readConfigFiles dirs;
      fromFiles = mergeFiles files;
      settings =
        if dotCargoConfig == true then
          fromFiles
        else if builtins.isAttrs dotCargoConfig then
          dotCargoConfig
        else
          { };
      envResult = env settings;
      # Without opting in, the files are not parsed, so that a file that
      # `builtins.fromTOML` cannot parse does not break the build.
      filesWithAppliedSettings = builtins.filter (
        file: mayHaveAppliedSettings { inherit appliesProfiles; } file.text
      ) files;
      nullWarnings = lib.optional (filesWithAppliedSettings != [ ]) (
        "crate2nix: ${lib.concatMapStringsSep ", " (file: toString file.path) filesWithAppliedSettings} "
        + "may have settings that crate2nix can apply (rustflags, rustdocflags, [env]${lib.optionalString appliesProfiles ", [profile.*]"}), "
        + "but they are not applied. Pass `dotCargoConfig = true` to Cargo.nix to apply them, "
        + "or `dotCargoConfig = false` to silence this warning. "
        + "A future release of crate2nix may apply them by default, as cargo does."
      );
    in
    assert lib.assertMsg
      (dotCargoConfig == null || builtins.isBool dotCargoConfig || builtins.isAttrs dotCargoConfig)
      "crate2nix: dotCargoConfig must be null, true, false or an attribute set, got: ${builtins.typeOf dotCargoConfig}";
    {
      inherit settings;
      env = envResult;
      warnings =
        if dotCargoConfig == null then
          nullWarnings
        else if dotCargoConfig == false then
          [ ]
        else
          map (warning: prefix + warning) (
            ignoredSettingsWarnings { inherit appliesProfiles; } settings ++ envResult.warnings
          );
    };

  /*
    Whether the text of a config file seems to have settings that crate2nix
    applies (rustflags, rustdocflags, `[env]`, and `[profile.*]` with
    `appliesProfiles`), without parsing it: with `dotCargoConfig = null`,
    such a file causes a warning.

    Extend this when crate2nix applies more settings.
  */
  mayHaveAppliedSettings =
    {
      appliesProfiles ? false,
    }:
    text:
    let
      tables = [ "env" ] ++ lib.optional appliesProfiles "profile";
      tablePattern = "(${lib.concatStringsSep "|" tables})";
    in
    lib.hasInfix "rustflags" text
    || lib.hasInfix "rustdocflags" text
    || builtins.any (
      line:
      builtins.match "[[:space:]]*(\\[[[:space:]]*${tablePattern}[[:space:]]*[].]|${tablePattern}[[:space:]]*[.=]).*" line
      != null
    ) (lib.splitString "\n" text);

  # `value`, after printing the `warnings` (a list of messages).
  withWarnings = warnings: value: lib.foldr lib.warn value warnings;

  /*
    Parses the expression of a `cfg(...)` key, e.g.
    `cfg(all(unix, target_arch = "x86_64"))`, into
    `{ all = [ ... ]; }`, `{ any = [ ... ]; }`, `{ not = expr; }`,
    `{ name = "unix"; }`, `{ key = "target_arch"; value = "x86_64"; }` or
    `{ literal = true; }`.
  */
  parseCfg =
    cfg:
    let
      body =
        if lib.hasPrefix "cfg(" cfg && lib.hasSuffix ")" cfg then
          lib.removeSuffix ")" (lib.removePrefix "cfg(" cfg)
        else
          fail "expected cfg(...)";
      fail = message: throw "crate2nix: .cargo/config.toml: cannot parse target.'${cfg}': ${message}";
      parts = builtins.split ''([(),=]|"[^"]*"|[A-Za-z_][A-Za-z0-9_]*)'' body;
      separators = builtins.filter builtins.isString parts;
      tokens = map builtins.head (builtins.filter builtins.isList parts);
      isIdent = token: builtins.match "[A-Za-z_][A-Za-z0-9_]*" token != null;
      isString = token: lib.hasPrefix "\"" token;
      next = tokens: if tokens == [ ] then null else builtins.head tokens;
      expect =
        token: tokens: if next tokens == token then builtins.tail tokens else fail "expected '${token}'";
      # Returns `{ expr; rest; }`.
      parseExpr =
        tokens:
        let
          token = next tokens;
          rest = builtins.tail tokens;
        in
        if token == null || !(isIdent token) then
          fail "expected an identifier"
        else if
          builtins.elem token [
            "all"
            "any"
            "not"
          ]
          && next rest == "("
        then
          let
            list = parseList [ ] (builtins.tail rest);
          in
          if token == "not" then
            if builtins.length list.exprs == 1 then
              {
                expr = {
                  not = builtins.head list.exprs;
                };
                inherit (list) rest;
              }
            else
              fail "not() takes one argument"
          else
            {
              expr = {
                ${token} = list.exprs;
              };
              inherit (list) rest;
            }
        else if next rest == "=" then
          let
            value = next (builtins.tail rest);
          in
          if value != null && isString value then
            {
              expr = {
                key = token;
                value = lib.removeSuffix "\"" (lib.removePrefix "\"" value);
              };
              rest = builtins.tail (builtins.tail rest);
            }
          else
            fail "expected a string after '${token} ='"
        else if token == "true" || token == "false" then
          {
            expr = {
              literal = token == "true";
            };
            inherit rest;
          }
        else
          {
            expr = {
              name = token;
            };
            inherit rest;
          };
      # The expressions of a list up to the closing ")", as `{ exprs; rest; }`.
      parseList =
        exprs: tokens:
        if next tokens == ")" then
          {
            inherit exprs;
            rest = builtins.tail tokens;
          }
        else
          let
            parsed = parseExpr tokens;
            exprs' = exprs ++ [ parsed.expr ];
          in
          if next parsed.rest == "," then
            parseList exprs' (builtins.tail parsed.rest)
          else
            {
              exprs = exprs';
              rest = expect ")" parsed.rest;
            };
      parsed = parseExpr tokens;
    in
    if !(builtins.all (separator: builtins.match "[[:space:]]*" separator != null) separators) then
      fail "unexpected characters"
    else if parsed.rest != [ ] then
      fail "unexpected '${builtins.head parsed.rest}'"
    else
      parsed.expr;

  /*
    Evaluates an expression from `parseCfg` like the generated Cargo.nix
    evaluates the `cfg(...)` of a dependency: for the target attributes
    `target` (see `makeDefaultTarget`), with `targetFeatures` for
    `target_feature` and `features` for `feature`.
  */
  evalCfg =
    {
      target,
      features ? [ ],
      targetFeatures ? [ ],
    }:
    let
      targetAttr = name: lib.removePrefix "target_" name;
      eval =
        expr:
        if expr ? all then
          builtins.all eval expr.all
        else if expr ? any then
          builtins.any eval expr.any
        else if expr ? not then
          !(eval expr.not)
        else if expr ? literal then
          expr.literal
        # Stable rustc never sets the bare `target_has_atomic`.
        else if expr ? name then
          expr.name != "target_has_atomic" && (target.${targetAttr expr.name} or false) == true
        else if expr.key == "feature" then
          builtins.elem expr.value features
        else if expr.key == "target_feature" then
          builtins.elem expr.value targetFeatures
        else if expr.key == "target_family" then
          builtins.elem expr.value (target.family or [ ])
        else if expr.key == "target_has_atomic" then
          builtins.elem expr.value (target.has_atomic or [ ])
        else
          expr.value == (target.${targetAttr expr.key} or null);
    in
    eval;
}
