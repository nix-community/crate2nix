{ lib, pkgs, crate2nix }:
let
  textFor = args: crate2nix.nextestFilterText ({
    config = { };
    src = ./.;
    filtersets = [ ];
  } // args);
  file = name: text: /. + builtins.unsafeDiscardStringContext (builtins.toFile name text);

  # The packages for cargo-nextest that `app` gets with `names`.
  crates = {
    app = {
      crateName = "app";
      version = "1.0.0";
      testTargets = [{ name = "cli"; path = "tests/cli.rs"; }];
      dependencies = [{ name = "my-server"; packageId = "my-server"; }];
    };
    my-server = {
      crateName = "my-server";
      version = "2.0.0";
      crateBin = [{ name = "worker"; } { name = "admin"; }];
      testTargets = [{ name = "api"; path = "tests/api.rs"; } { name = "db"; path = "tests/db.rs"; }];
      dependencies = [{ name = "macros"; packageId = "macros"; }];
    };
    macros = { crateName = "macros"; version = "3.0.0"; procMacro = true; };
  };
  packagesFor = filterText: (pkgs.callPackage ./cargoNixInternal.nix {
    inherit crates;
    rootFeatures = [ "default" ];
    workspaceMemberIds = builtins.attrNames crates;
  }).nextestPackages { crateConfig = crates.app; inherit filterText; };
  testNamed = {
    "binary(api)" = { my-server = [ "test/api" ]; };
    "binary_id(my-server::api)" = { my-server = [ "lib/my_server" "test/api" ]; };
    "binary_id(my-server::bin/admin) | package(macros)" = {
      my-server = [ "lib/my_server" "bin/admin" ];
      macros = [ "proc-macro/macros" ];
    };
    # The binary ID of the library `my_server`.
    "binary_id(my-server)" = { my-server = [ "lib/my_server" ]; };
    # Any occurrence counts: too many names are fine.
    "test(workers)" = { my-server = [ "bin/worker" ]; };
    "binary(my_server)" = { my-server = [ "lib/my_server" ]; };
  };
  othersFor = filterText: lib.listToAttrs (map
    (p: lib.nameValuePair p.name (map (t: "${t.kind}/${t.name}") p.targets))
    (packagesFor filterText).others);
in
{
  # The text itself, where names can only be literal.
  testLiteral = rec {
    expr = map (filterset: textFor { filtersets = [ filterset ]; }) expected;
    expected = [
      ""
      "all()"
      "binary(api)"
      "binary(=api) - test(=a)"
      "binary_id( my-server::bin/serve )"
      "not package (my-server)\n& binary\n(\napi)"
      "test(a(b)) | binary_path(api)"
      # Patterns for tests and their groups.
      "test(/^db::/) | test(~db) & test (\n#db*) - group(a*)"
      "binary(cli) and test(/^db::[a-z]+\\d$/)"
      "test(/^db::(a.*|b[0-9])$/)"
    ];
  };

  testUncertain = {
    expr = builtins.filter (filterset: textFor { filtersets = [ filterset ]; } != null) [
      "binary(api*)"
      "binary(#api)"
      "binary( ~api)"
      "binary(\r\n /api/)"
      "binary_id(my-{a,b}::api)"
      "binary_id(my-server::ap?)"
      "all() & (package([ab]))"
      "binary(a(b*)"
      "binary(a*(b)"
      "binary(api*"
      "binary(a\\,b)"
      # They need the dependencies.
      "deps(my-server)"
      "test(a) | rdeps(=my-server)"
      "test(a) | binary(api*)"
      "binary(api\\n*)"
      "binary(\\n~api)"
      # Not of packages or targets, but this isn't a parser.
      "binary(cli) & test(/a(b*)/)"
    ];
    expected = [ ];
  };

  testConfig = {
    expr = map (config: textFor { inherit config; filtersets = [ "test(b)" ]; }) [
      { profile.default.retries = 2; }
      {
        profile.default = {
          default-filter = "not binary(slow)";
          overrides = [{ filter = "binary_id(a::b)"; platform = "cfg(unix)"; }];
        };
        scripts.setup.db.command = [ pkgs.hello ./. "start" ];
      }
      { profile.ci.overrides = [{ filter = "deps(a)"; }]; }
      # Lists and tables of TOML aren't patterns.
      (file "nextest.toml" "[[profile.default.overrides]]\nfilter = 'binary(a)'\nplatform = { host = 'cfg(unix)' }\n[profile.ci]")
      (file "nextest.toml" "filter = 'test(/\\d/)'")
      # `binary(c)`
      (file "nextest.toml" "filter = \"b\\u0069nary(c)\"")
      (file "nextest.toml" "filter = \"b\\x69nary(c)\"")
      (file "nextest.toml" "filter = \"\"\"bin\\\n  ary(c)\"\"\"")
      (file "nextest.toml" "filter = \"\"\"bin\\ \n  ary(c)\"\"\"")
      # The content isn't known without building it.
      (pkgs.writeText "nextest.toml" "")
      "/some/nextest.toml"
    ];
    expected = [
      "test(b)"
      "not binary(slow)\nbinary_id(a::b)\ncfg(unix)\nstart\ntest(b)"
      null
      "[[profile.default.overrides]]\nfilter = 'binary(a)'\nplatform = { host = 'cfg(unix)' }\n[profile.ci]\ntest(b)"
      "filter = 'test(/\\d/)'\ntest(b)"
      null
      null
      null
      null
      null
      null
    ];
  };

  # Without `config`: whether the source has a `.config/nextest.toml`.
  testImplicitConfig = {
    expr = map (src: textFor { inherit src; filtersets = [ "binary(b)" ]; }) [
      ./.
      (lib.cleanSource ./.)
      ./nextestImplicitConfig
      (lib.cleanSource ./nextestImplicitConfig)
      # It may have one: an archive, and what isn't known without building it.
      ./nextestNames.nix
      pkgs.hello
      "/some/source"
    ];
    expected = [ "binary(b)" "binary(b)" null null null null null ];
  };

  testNoOthers = {
    expr = { inherit (packagesFor "binary(cli) | binary_id(app::cli)") others; own = (packagesFor "").package.targets; };
    expected = {
      others = [ ];
      own = [{ kind = "lib"; name = "app"; } { kind = "test"; name = "cli"; }];
    };
  };

  testNamedOthers = {
    expr = lib.genAttrs (builtins.attrNames testNamed) othersFor;
    expected = testNamed;
  };

  testAllOthers = {
    expr = {
      targets = othersFor null;
      dependencies = map (p: map (d: d.name) p.dependencies) ([ (packagesFor null).package ] ++ (packagesFor null).others);
      withNames = map (p: p.dependencies) ([ (packagesFor "my-server").package ] ++ (packagesFor "my-server").others);
    };
    expected = {
      targets = {
        my-server = [ "lib/my_server" "bin/worker" "bin/admin" "test/api" "test/db" ];
        macros = [ "proc-macro/macros" ];
      };
      dependencies = [ [ "my-server" ] [ ] [ "macros" ] ];
      withNames = [ [ ] [ ] ];
    };
  };
}
