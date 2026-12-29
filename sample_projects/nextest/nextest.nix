# Checks that run the tests of a workspace member with cargo-nextest, on top
# of crate2nixConfig's `mkCheck`. Copy this file into your project.
#
# nextest runs the test executables that crate2nix has built, without cargo.
# What it would ask cargo for (`cargo metadata` and the executables of the
# build) comes from the check's context and from `tests.json`. Its archive
# format isn't stable: tested with cargo-nextest 0.9.151.
{ lib, mkCheck }:
rec {
  # `cargo-metadata.json` and `binaries-metadata.json` for nextest, for the
  # context of a check. The paths are below /workspace, which `check` maps to
  # the directory where the tests run.
  metadata = { crate, testBinaries, binaries, pkgs, ... }:
    let
      root = "/workspace";
      id = "path+file://${root}#${crate.crateName}@${crate.version}";
      crateJson = builtins.toJSON {
        inherit id root;
        inherit (crate) crateName version edition;
      };
    in
    pkgs.buildPackages.runCommand "${crate.crateName}-nextest-metadata"
      {
        nativeBuildInputs = [ pkgs.buildPackages.jq ];
        inherit crateJson;
        passAsFile = [ "crateJson" ];
      } ''
      mkdir $out
      # A crate without executables has no bin/.
      bins=$(if [ -d ${binaries}/bin ]; then ls ${binaries}/bin; fi | jq -R . | jq -s .)

      jq --slurpfile tests ${testBinaries}/tests.json '. as $a | {
        packages: [{
          name: .crateName, version, id, edition, source: null, dependencies: [], features: {},
          manifest_path: (.root + "/Cargo.toml"),
          targets: [$tests[0][] | {
            kind: [.kind], crate_types: [if .kind == "lib" then "lib" else "bin" end],
            name, src_path: ($a.root + "/" + .kind + "/" + .name + ".rs"),
            edition: $a.edition, doc: false, doctest: false, test: true
          }]
        }],
        workspace_members: [.id], workspace_default_members: [.id],
        resolve: { nodes: [{ id, dependencies: [], deps: [], features: [] }], root: .id },
        target_directory: (.root + "/target"), version: 1, workspace_root: .root, metadata: null
      }' "$crateJsonPath" > $out/cargo-metadata.json

      jq --slurpfile tests ${testBinaries}/tests.json --argjson bins "$bins" '. as $a | {
        "rust-build-meta": {
          "target-directory": (.root + "/target"), "base-output-directories": ["debug"],
          "non-test-binaries": { (.id): [$bins[] | {
            name: ., kind: "bin-exe", path: ("debug/" + .), "build-platform": "target"
          }] },
          "build-script-out-dirs": {}, "linked-paths": [], "target-platforms": [], "target-platform": null
        },
        # The ids of the test binaries, as nextest derives them from the
        # targets: <crate>, <crate>::<test> and <crate>::bin/<bin>.
        "rust-binaries": ($tests[0] | with_entries(.key as $file | .value as $t
          | ($a.crateName + { lib: "", test: ("::" + $t.name), bin: ("::bin/" + $t.name) }[$t.kind]) as $id
          | { key: $id, value: {
            "binary-id": $id, "binary-name": $t.name, "package-id": $a.id, kind: $t.kind,
            "binary-path": ($a.root + "/target/debug/deps/" + $file), "build-platform": "target"
          } }))
      }' "$crateJsonPath" > $out/binaries-metadata.json
    '';

  # The tests as `cargo nextest archive` packs them, `tests.tar.zst`, e.g. for
  # a NixOS VM: `cargo-nextest nextest run --archive-file <archive>/tests.tar.zst
  # --workspace-remap <the crate's directory>`.
  #
  # `env!("CARGO_BIN_EXE_<name>")` in a test is a path in the store, in the test
  # build. Nix doesn't see it in a compressed file, so a link keeps the test
  # build with the archive. On a machine without it, only tests that use
  # nextest's variable `NEXTEST_BIN_EXE_<name>` find the executable.
  archive = context@{ crate, testBinaries, binaries, pkgs, ... }:
    pkgs.buildPackages.runCommand "${crate.crateName}-nextest-archive"
      { nativeBuildInputs = [ pkgs.buildPackages.zstd ]; } ''
      mkdir -p $out target/nextest target/debug/deps
      cp ${metadata context}/*.json target/nextest/
      cp ${testBinaries}/tests/* target/debug/deps/
      if [ -d ${binaries}/bin ]; then cp ${binaries}/bin/* target/debug/; fi
      tar --sort=name --mtime=@1 --owner=0 --group=0 --numeric-owner -c target | zstd -o $out/tests.tar.zst
      ln -s ${testBinaries} $out/test-build
    '';

  # A check that runs the tests.
  #
  # filter: a filterset, e.g. "binary(db)", or null for all tests
  # config: the content of the nextest config file
  # flags: more arguments for `nextest run`, e.g. [ "--partition" "hash:1/2" ]
  # inputs, env: as for `mkCheck`, after those of `test.run."*"`. Other settings of
  #   `test.run` (of single targets, `enable`, `flags`, `preRun`) don't apply.
  # preRun: shell commands before nextest runs, after the setup hooks
  # postRun: shell commands after the tests passed, e.g. to copy files to $out
  check =
    { filter ? null
    , config ? ""
    , flags ? [ ]
    , inputs ? [ ]
    , env ? { }
    , preRun ? ""
    , postRun ? ""
    }:
    mkCheck {
      inputs = { pkgs, testRun, ... }: [ pkgs.buildPackages.cargo-nextest ] ++ testRun."*".inputs ++ inputs;
      env = { testRun, ... }: testRun."*".env // env;
      script = context@{ testBinaries, binaries, pkgs, ... }: ''
        # Copies, as `std::env::current_exe()` shouldn't be in the store.
        mkdir -p target/debug/deps
        cp ${testBinaries}/tests/* target/debug/deps/
        if [ -d ${binaries}/bin ]; then cp ${binaries}/bin/* target/debug/; fi
        chmod -R u+w target
        export INSTA_WORKSPACE_ROOT=$PWD INSTA_UPDATE=''${INSTA_UPDATE:-no}
        ${preRun}
        cargo-nextest nextest run \
          --cargo-metadata ${metadata context}/cargo-metadata.json \
          --binaries-metadata ${metadata context}/binaries-metadata.json \
          --workspace-remap "$PWD" --target-dir-remap "$PWD/target" \
          --config-file ${pkgs.buildPackages.writeText "nextest.toml" config} --user-config-file none \
          --show-progress none ${lib.escapeShellArgs (lib.optionals (filter != null) [ "-E" filter ] ++ flags)}
        ${postRun}
      '';
    };

  # `checks` for groups of tests, `{ <name> = <arguments of `check` with a
  # filter>; }`, each in a derivation of its own, `nextest-<name>`, and
  # `nextest-rest` for all tests in none of them.
  groupChecks = groups:
    let
      rest.filter = lib.concatMapStringsSep " and " (group: "not (${group.filter})") (builtins.attrValues groups);
    in
    lib.mapAttrs'
      (name: args: lib.nameValuePair "nextest-${name}" { enable = true; check = check args; })
      ({ inherit rest; } // groups);

  # `checks` that split the tests into `count` derivations.
  partitionChecks = count: args:
    lib.listToAttrs (map
      (n: lib.nameValuePair "nextest-${toString n}of${toString count}" {
        enable = true;
        check = check (args // {
          flags = args.flags or [ ] ++ [ "--partition" "hash:${toString n}/${toString count}" ];
        });
      })
      (lib.range 1 count));
}
