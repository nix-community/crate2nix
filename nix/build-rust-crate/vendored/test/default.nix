{
  lib,
  buildPackages,
  buildRustCrate,
  callPackage,
  releaseTools,
  runCommand,
  runCommandCC,
  stdenv,
  symlinkJoin,
  testers,
  writeTextFile,
  pkgsCross,
  zlib,
}:

let
  mkCrate =
    buildRustCrate: args:
    let
      p = {
        crateName = "nixtestcrate";
        version = "0.1.0";
        authors = [ "Test <test@example.com>" ];
      }
      // args;
    in
    buildRustCrate p;
  mkHostCrate = mkCrate buildRustCrate;

  mkCargoToml =
    {
      name,
      crateVersion ? "0.1.0",
      path ? "Cargo.toml",
    }:
    mkFile path ''
      [package]
      name = ${builtins.toJSON name}
      version = ${builtins.toJSON crateVersion}
    '';

  mkFile =
    destination: text:
    writeTextFile {
      name = "src";
      destination = "/${destination}";
      inherit text;
    };

  mkBin =
    name:
    mkFile name ''
      use std::env;
      fn main() {
        let name: String = env::args().nth(0).unwrap();
        println!("executed {}", name);
      }
    '';

  mkBinExtern =
    name: extern:
    mkFile name ''
      extern crate ${extern};
      fn main() {
        assert_eq!(${extern}::test(), 23);
      }
    '';

  mkTestFile =
    name: functionName:
    mkFile name ''
      #[cfg(test)]
      #[test]
      fn ${functionName}() {
        assert!(true);
      }
    '';
  mkTestFileWithMain =
    name: functionName:
    mkFile name ''
      #[cfg(test)]
      #[test]
      fn ${functionName}() {
        assert!(true);
      }

      fn main() {}
    '';

  mkLib = name: mkFile name "pub fn test() -> i32 { return 23; }";

  mkTest =
    crateArgs:
    let
      crate = mkHostCrate (
        removeAttrs crateArgs [
          "expectedTestOutputs"
          "expectedTestBinaries"
        ]
      );
      hasTests = crateArgs.buildTests or false;
      expectedTestOutputs = crateArgs.expectedTestOutputs or null;
      expectedTestBinaries = crateArgs.expectedTestBinaries or [ ];
      binaries = map (v: lib.escapeShellArg v.name) (crateArgs.crateBin or [ ]);
      isLib = crateArgs ? libName || crateArgs ? libPath;
      crateName = crateArgs.crateName or "nixtestcrate";
      libName = crateArgs.libName or crateName;

      libTestBinary =
        if !isLib then
          null
        else
          mkHostCrate {
            crateName = "run-test-${crateName}";
            dependencies = [ crate ];
            src = mkBinExtern "src/main.rs" libName;
          };

    in
    assert expectedTestOutputs != null -> hasTests;
    assert hasTests -> expectedTestOutputs != null;

    runCommand "run-buildRustCrate-${crateName}-test"
      {
        nativeBuildInputs = [ crate ];
      }
      (
        if !hasTests then
          ''
            ${lib.concatMapStringsSep "\n" (
              binary:
              # Can't actually run the binary when cross-compiling
              (lib.optionalString (stdenv.hostPlatform != stdenv.buildPlatform) "type ") + binary
            ) binaries}
            ${lib.optionalString isLib ''
              test -e ${crate}/lib/*.rlib || exit 1
              ${lib.optionalString (stdenv.hostPlatform != stdenv.buildPlatform) "test -x "} \
                ${libTestBinary}/bin/run-test-${crateName}
            ''}
            touch $out
          ''
        else if stdenv.hostPlatform == stdenv.buildPlatform then
          ''
            ${lib.concatMapStringsSep "\n" (
              b:
              "test -x ${crate}/tests/${lib.escapeShellArg b} || { echo 'expected test binary \"${b}\" not found in:'; ls ${crate}/tests; exit 23; }"
            ) expectedTestBinaries}
            for file in ${crate}/tests/*; do
              $file 2>&1 >> $out
            done
            set -e
            ${lib.concatMapStringsSep "\n" (
              o: "grep '${o}' $out || {  echo 'output \"${o}\" not found in:'; cat $out; exit 23; }"
            ) expectedTestOutputs}
          ''
        else
          ''
            for file in ${crate}/tests/*; do
              test -x "$file"
            done
            touch "$out"
          ''
      );

  /*
    Returns a derivation that asserts that the crate specified by `crateArgs`
    has the specified files as output.

    `name` is used as part of the derivation name that performs the checking.

    `mkCrate` can be used to override the `mkCrate` call/implementation to use to
    override the `buildRustCrate`, useful for cross compilation. Uses `mkHostCrate` by default.

    `crateArgs` is passed to `mkCrate` to build the crate with `buildRustCrate`

    `expectedFiles` contains a list of expected file paths in the output. E.g.
    `[ "./bin/my_binary" ]`.

    `output` specifies the name of the output to use. By default, the default
    output is used but e.g. `output = "lib";` will cause the lib output
    to be checked instead. You do not need to specify any directories.
  */
  assertOutputs =
    {
      name,
      mkCrate ? mkHostCrate,
      crateArgs,
      expectedFiles,
      output ? null,
    }:
    assert (builtins.isString name);
    assert (builtins.isAttrs crateArgs);
    assert (builtins.isList expectedFiles);

    let
      crate = mkCrate (removeAttrs crateArgs [ "expectedTestOutput" ]);
      crateOutput = if output == null then crate else crate."${output}";
      expectedFilesFile = writeTextFile {
        name = "expected-files-${name}";
        text =
          let
            sorted = builtins.sort (a: b: a < b) expectedFiles;
            concatenated = builtins.concatStringsSep "\n" sorted;
          in
          "${concatenated}\n";
      };
    in
    runCommand "assert-outputs-${name}"
      {
      }
      (
        ''
          local actualFiles=$(mktemp)

          cd "${crateOutput}"
          find . -type f \
            | sort \
        ''
        # sed out the hash because it differs per platform
        + ''
            | sed 's/-${crate.metadata}//g' \
            > "$actualFiles"
          diff -q ${expectedFilesFile} "$actualFiles" > /dev/null || {
            echo -e "\033[0;1;31mERROR: Difference in expected output files in ${crateOutput} \033[0m" >&2
            echo === Got:
            sed -e 's/^/  /' $actualFiles
            echo === Expected:
            sed -e 's/^/  /' ${expectedFilesFile}
            echo === Diff:
            diff -u ${expectedFilesFile} $actualFiles |\
              tail -n +3 |\
              sed -e 's/^/  /'
            exit 1
          }
          touch $out
        ''
      );

in
rec {

  tests = lib.recurseIntoAttrs (
    let
      cases = rec {
        libPath = {
          libPath = "src/my_lib.rs";
          src = mkLib "src/my_lib.rs";
        };
        srcLib = {
          src = mkLib "src/lib.rs";
        };

        # This used to be supported by cargo but as of 1.40.0 I can't make it work like that with just cargo anymore.
        # This might be a regression or deprecated thing they finally removed…
        # customLibName =  { libName = "test_lib"; src = mkLib "src/test_lib.rs"; };
        # rustLibTestsCustomLibName = {
        #   libName = "test_lib";
        #   src = mkTestFile "src/test_lib.rs" "foo";
        #   buildTests = true;
        #   expectedTestOutputs = [ "test foo ... ok" ];
        # };

        customLibNameAndLibPath = {
          libName = "test_lib";
          libPath = "src/best-lib.rs";
          src = mkLib "src/best-lib.rs";
        };
        crateBinWithPath = {
          crateBin = [
            {
              name = "test_binary1";
              path = "src/foobar.rs";
            }
          ];
          src = mkBin "src/foobar.rs";
        };
        crateBinNoPath1 = {
          crateBin = [ { name = "my-binary2"; } ];
          src = mkBin "src/my_binary2.rs";
        };
        crateBinNoPath2 = {
          crateBin = [
            { name = "my-binary3"; }
            { name = "my-binary4"; }
          ];
          src = symlinkJoin {
            name = "buildRustCrateMultipleBinariesCase";
            paths = [
              (mkBin "src/bin/my_binary3.rs")
              (mkBin "src/bin/my_binary4.rs")
            ];
          };
        };
        crateBinNoPath3 = {
          crateBin = [ { name = "my-binary5"; } ];
          src = mkBin "src/bin/main.rs";
        };
        crateBinNoPath4 = {
          crateBin = [ { name = "my-binary6"; } ];
          src = mkBin "src/main.rs";
        };
        crateBinRename1 = {
          crateBin = [ { name = "my-binary-rename1"; } ];
          src = mkBinExtern "src/main.rs" "foo_renamed";
          dependencies = [
            (mkHostCrate {
              crateName = "foo";
              src = mkLib "src/lib.rs";
            })
          ];
          crateRenames = {
            "foo" = "foo_renamed";
          };
        };
        crateBinRename2 = {
          crateBin = [ { name = "my-binary-rename2"; } ];
          src = mkBinExtern "src/main.rs" "foo_renamed";
          dependencies = [
            (mkHostCrate {
              crateName = "foo";
              libName = "foolib";
              src = mkLib "src/lib.rs";
            })
          ];
          crateRenames = {
            "foo" = "foo_renamed";
          };
        };
        crateBinRenameMultiVersion =
          let
            crateWithVersion =
              version:
              mkHostCrate {
                crateName = "my_lib";
                inherit version;
                src = mkFile "src/lib.rs" ''
                  pub const version: &str = "${version}";
                '';
              };
            depCrate01 = crateWithVersion "0.1.2";
            depCrate02 = crateWithVersion "0.2.1";
          in
          {
            crateName = "my_bin";
            src = symlinkJoin {
              name = "my_bin_src";
              paths = [
                (mkFile "src/main.rs" ''
                  #[test]
                  fn my_lib_01() { assert_eq!(lib01::version, "0.1.2"); }

                  #[test]
                  fn my_lib_02() { assert_eq!(lib02::version, "0.2.1"); }

                  fn main() { }
                '')
              ];
            };
            dependencies = [
              depCrate01
              depCrate02
            ];
            crateRenames = {
              "my_lib" = [
                {
                  version = "0.1.2";
                  rename = "lib01";
                }
                {
                  version = "0.2.1";
                  rename = "lib02";
                }
              ];
            };
            buildTests = true;
            expectedTestOutputs = [
              "test my_lib_01 ... ok"
              "test my_lib_02 ... ok"
            ];
          };
        rustLibTestsDefault = {
          src = mkTestFile "src/lib.rs" "baz";
          buildTests = true;
          expectedTestOutputs = [ "test baz ... ok" ];
        };
        rustLibTestsCustomLibPath = {
          libPath = "src/test_path.rs";
          src = mkTestFile "src/test_path.rs" "bar";
          buildTests = true;
          expectedTestOutputs = [ "test bar ... ok" ];
        };
        rustLibTestsCustomLibPathWithTests = {
          libPath = "src/test_path.rs";
          src = symlinkJoin {
            name = "rust-lib-tests-custom-lib-path-with-tests-dir";
            paths = [
              (mkTestFile "src/test_path.rs" "bar")
              (mkTestFile "tests/something.rs" "something")
            ];
          };
          buildTests = true;
          expectedTestOutputs = [
            "test bar ... ok"
            "test something ... ok"
          ];
        };
        rustLibTestsWithDevDependency =
          let
            devDep = mkHostCrate {
              crateName = "dev-dep";
              src = mkLib "src/lib.rs";
            };
          in
          {
            src = mkFile "src/lib.rs" ''
              #[cfg(test)]
              mod tests {
                  #[test]
                  fn uses_dev_dep() {
                      assert_eq!(dev_dep::test(), 23);
                  }
              }
            '';
            devDependencies = [ devDep ];
            buildTests = true;
            expectedTestOutputs = [ "test tests::uses_dev_dep ... ok" ];
          };
        rustBinTestsCombined = {
          src = symlinkJoin {
            name = "rust-bin-tests-combined";
            paths = [
              (mkTestFileWithMain "src/main.rs" "src_main")
              (mkTestFile "tests/foo.rs" "tests_foo")
              (mkTestFile "tests/bar.rs" "tests_bar")
            ];
          };
          buildTests = true;
          expectedTestOutputs = [
            "test src_main ... ok"
            "test tests_foo ... ok"
            "test tests_bar ... ok"
          ];
        };
        rustBinTestsSubdirCombined = {
          src = symlinkJoin {
            name = "rust-bin-tests-subdir-combined";
            paths = [
              (mkTestFileWithMain "src/main.rs" "src_main")
              (mkTestFile "tests/foo/main.rs" "tests_foo")
              (mkTestFile "tests/bar/main.rs" "tests_bar")
            ];
          };
          buildTests = true;
          # Cargo names tests/<dir>/main.rs as <dir>, not <dir>_main.
          expectedTestBinaries = [
            "foo"
            "bar"
          ];
          expectedTestOutputs = [
            "test src_main ... ok"
            "test tests_foo ... ok"
            "test tests_bar ... ok"
          ];
        };
        rustBinTestsFlatMainSuffix = {
          # A flat-style test whose name happens to end in _main must keep
          # its suffix — only tests/<dir>/main.rs gets the _main stripped.
          src = symlinkJoin {
            name = "rust-bin-tests-flat-main-suffix";
            paths = [
              (mkTestFileWithMain "src/main.rs" "src_main")
              (mkTestFile "tests/foo_main.rs" "flat_test")
            ];
          };
          buildTests = true;
          expectedTestBinaries = [ "foo_main" ];
          expectedTestOutputs = [
            "test src_main ... ok"
            "test flat_test ... ok"
          ];
        };
        rustBinTestsCargoBinExe = {
          # Integration tests locate the crate's own binary via
          # `env!("CARGO_BIN_EXE_<name>")`, which cargo sets automatically.
          crateName = "my-crate";
          src = symlinkJoin {
            name = "rust-bin-tests-cargo-bin-exe";
            paths = [
              (mkFile "src/main.rs" ''
                fn main() { println!("hello from my-crate"); }
              '')
              (mkFile "tests/run_bin.rs" ''
                #[test]
                fn runs_binary() {
                    let bin = env!("CARGO_BIN_EXE_my-crate");
                    let out = std::process::Command::new(bin)
                        .output()
                        .expect("spawn");
                    assert!(out.status.success());
                    assert_eq!(
                        String::from_utf8_lossy(&out.stdout).trim(),
                        "hello from my-crate"
                    );
                }
              '')
            ];
          };
          buildTests = true;
          expectedTestOutputs = [
            "test runs_binary ... ok"
          ];
        };
        rustBinTestsCargoBinExeAutoDetect = {
          # Verify CARGO_BIN_EXE_<name> is also set for auto-detected
          # src/bin/*.rs binaries, not just src/main.rs or explicit
          # crateBin entries.
          crateName = "multi-bin";
          src = symlinkJoin {
            name = "rust-bin-tests-cargo-bin-exe-auto";
            paths = [
              (mkFile "src/lib.rs" "")
              (mkFile "src/bin/tool-a.rs" ''
                fn main() { println!("tool-a ran"); }
              '')
              (mkFile "src/bin/tool-b.rs" ''
                fn main() { println!("tool-b ran"); }
              '')
              (mkFile "tests/run_tools.rs" ''
                #[test]
                fn runs_both() {
                    for (bin, want) in [
                        (env!("CARGO_BIN_EXE_tool-a"), "tool-a ran"),
                        (env!("CARGO_BIN_EXE_tool-b"), "tool-b ran"),
                    ] {
                        let out = std::process::Command::new(bin)
                            .output()
                            .expect("spawn");
                        assert!(out.status.success());
                        assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), want);
                    }
                }
              '')
            ];
          };
          buildTests = true;
          expectedTestOutputs = [
            "test runs_both ... ok"
          ];
        };
        # With `testKinds`, only the selected kinds of tests are built, and
        # only what they need: the code that must not be compiled fails to.
        rustTestKindsLib = {
          src = symlinkJoin {
            name = "rust-test-kinds-lib";
            paths = [
              (mkFile "src/lib.rs" ''
                // The library itself is not needed by the library's tests.
                #[cfg(not(test))]
                compile_error!("the library itself was built");

                #[test]
                fn lib_test() {}
              '')
              (mkFile "src/main.rs" ''
                compile_error!("a binary was built");
              '')
              (mkFile "tests/integration.rs" ''
                compile_error!("an integration test was built");
              '')
            ];
          };
          buildTests = true;
          testKinds = [ "lib" ];
          expectedTestOutputs = [ "test lib_test ... ok" ];
        };
        rustTestKindsLibAndBins = {
          crateName = "kinds";
          src = symlinkJoin {
            name = "rust-test-kinds-lib-and-bins";
            paths = [
              (mkFile "src/lib.rs" ''
                pub fn answer() -> i32 { 23 }

                #[test]
                fn lib_test() {}
              '')
              # The tests of the binaries need the library itself.
              (mkFile "src/main.rs" ''
                fn main() {}

                #[test]
                fn bin_test() {
                    assert_eq!(kinds::answer(), 23);
                }
              '')
              (mkFile "tests/integration.rs" ''
                compile_error!("an integration test was built");
              '')
            ];
          };
          buildTests = true;
          testKinds = [
            "lib"
            "bin"
          ];
          expectedTestOutputs = [
            "test lib_test ... ok"
            "test bin_test ... ok"
          ];
        };
        rustTestKindsIntegrationTests = {
          crateName = "kinds";
          src = symlinkJoin {
            name = "rust-test-kinds-integration-tests";
            paths = [
              (mkFile "src/lib.rs" ''
                pub fn answer() -> i32 { 23 }

                #[cfg(test)]
                compile_error!("the library's tests were built");
              '')
              (mkFile "src/main.rs" ''
                fn main() { println!("hello from kinds"); }

                #[cfg(test)]
                compile_error!("the binary's tests were built");
              '')
              (mkFile "tests/integration.rs" ''
                #[test]
                fn integration_test() {
                    assert_eq!(kinds::answer(), 23);
                    let out = std::process::Command::new(env!("CARGO_BIN_EXE_kinds"))
                        .output()
                        .expect("spawn");
                    assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "hello from kinds");
                }
              '')
            ];
          };
          buildTests = true;
          testKinds = [ "test" ];
          expectedTestOutputs = [ "test integration_test ... ok" ];
        };
        # The tests of the binaries need the library itself only if there
        # are binaries.
        rustTestKindsBinsWithoutBinaries = {
          src = mkFile "src/lib.rs" ''
            #[cfg(not(test))]
            compile_error!("the library itself was built");

            #[test]
            fn lib_test() {}
          '';
          buildTests = true;
          testKinds = [
            "lib"
            "bin"
          ];
          expectedTestOutputs = [ "test lib_test ... ok" ];
        };
        # With `testKinds`, the integration tests compile in parallel, each
        # with the library and CARGO_BIN_EXE_<name>.
        rustTestKindsParallelIntegrationTests =
          let
            integrationTest = name: ''
              #[test]
              fn ${name}() {
                  assert_eq!(kinds::answer(), 23);
                  let out = std::process::Command::new(env!("CARGO_BIN_EXE_kinds"))
                      .output()
                      .expect("spawn");
                  assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "hello from kinds");
              }
            '';
          in
          {
            crateName = "kinds";
            src = symlinkJoin {
              name = "rust-test-kinds-parallel-integration-tests";
              paths = [
                (mkFile "src/lib.rs" "pub fn answer() -> i32 { 23 }")
                (mkFile "src/main.rs" ''
                  fn main() { println!("hello from kinds"); }
                '')
                (mkFile "tests/first.rs" (integrationTest "first"))
                (mkFile "tests/second.rs" (integrationTest "second"))
                (mkFile "tests/third_main.rs" (integrationTest "third"))
                (mkFile "tests/fourth/main.rs" (integrationTest "fourth"))
                # Also matches tests/*/main.rs; built once.
                (mkFile "tests/main.rs" (integrationTest "fifth"))
                # rustc writes both to target/bin/sixth_test: built one after
                # the other.
                (mkFile "tests/sixth-test.rs" (integrationTest "sixth_dash"))
                (mkFile "tests/sixth_test.rs" (integrationTest "sixth_underscore"))
                # The same, but `find` always lists tests/*/main.rs after
                # tests/*.rs, so the one without `-` comes first on every file
                # system: it must still be built last.
                (mkFile "tests/seventh_test.rs" (integrationTest "seventh_underscore"))
                (mkFile "tests/seventh-test/main.rs" (integrationTest "seventh_dash"))
              ];
            };
            buildTests = true;
            testKinds = [ "test" ];
            expectedTestBinaries = [
              "first"
              "second"
              "third_main"
              "fourth"
              "main"
              "sixth-test"
              "sixth_test"
              "seventh-test"
              "seventh_test"
            ];
            expectedTestOutputs = [
              "test first ... ok"
              "test second ... ok"
              "test third ... ok"
              "test fourth ... ok"
              "test fifth ... ok"
              "test sixth_dash ... ok"
              "test sixth_underscore ... ok"
              "test seventh_dash ... ok"
              "test seventh_underscore ... ok"
            ];
          };
        # Integration tests without binaries: no CARGO_BIN_EXE_<name>.
        rustTestKindsParallelIntegrationTestsWithoutBinaries = {
          crateName = "kinds";
          src = symlinkJoin {
            name = "rust-test-kinds-parallel-integration-tests-without-binaries";
            paths = [
              (mkFile "src/lib.rs" "pub fn answer() -> i32 { 23 }")
              (mkFile "tests/first.rs" ''
                #[test]
                fn first() { assert_eq!(kinds::answer(), 23); }
              '')
              (mkFile "tests/second.rs" ''
                #[test]
                fn second() { assert_eq!(kinds::answer(), 23); }
              '')
            ];
          };
          buildTests = true;
          testKinds = [ "test" ];
          expectedTestBinaries = [
            "first"
            "second"
          ];
          expectedTestOutputs = [
            "test first ... ok"
            "test second ... ok"
          ];
        };
        # Without integration tests, neither the library itself nor the
        # binaries (for CARGO_BIN_EXE_<name>) are needed.
        rustTestKindsNoIntegrationTests = {
          src = symlinkJoin {
            name = "rust-test-kinds-no-integration-tests";
            paths = [
              (mkFile "src/lib.rs" ''
                #[cfg(not(test))]
                compile_error!("the library itself was built");

                #[test]
                fn lib_test() {}
              '')
              (mkFile "src/main.rs" ''
                #[cfg(not(test))]
                compile_error!("a binary was built");

                fn main() {}
              '')
            ];
          };
          buildTests = true;
          testKinds = [
            "lib"
            "test"
          ];
          expectedTestOutputs = [ "test lib_test ... ok" ];
        };
        linkAgainstRlibCrate = {
          crateName = "foo";
          src = mkFile "src/main.rs" ''
            extern crate somerlib;
            fn main() {}
          '';
          dependencies = [
            (mkHostCrate {
              crateName = "somerlib";
              type = [ "rlib" ];
              src = mkLib "src/lib.rs";
            })
          ];
        };
        buildScriptDeps =
          let
            depCrate =
              buildRustCrate: boolVal:
              mkCrate buildRustCrate {
                crateName = "bar";
                src = mkFile "src/lib.rs" ''
                  pub const baz: bool = ${boolVal};
                '';
              };
          in
          {
            crateName = "foo";
            src = symlinkJoin {
              name = "build-script-and-main";
              paths = [
                (mkFile "src/main.rs" ''
                  extern crate bar;
                  #[cfg(test)]
                  #[test]
                  fn baz_false() { assert!(!bar::baz); }
                  fn main() { }
                '')
                (mkFile "build.rs" ''
                  extern crate bar;
                  fn main() { assert!(bar::baz); }
                '')
              ];
            };
            buildDependencies = [ (depCrate buildPackages.buildRustCrate "true") ];
            dependencies = [ (depCrate buildRustCrate "false") ];
            buildTests = true;
            expectedTestOutputs = [ "test baz_false ... ok" ];
          };
        buildScriptFeatureEnv = {
          crateName = "build-script-feature-env";
          features = [
            "some-feature"
            "some-c++17-thing"
            "crate/another_feature"
          ];
          src = symlinkJoin {
            name = "build-script-feature-env";
            paths = [
              (mkFile "src/main.rs" ''
                #[cfg(test)]
                #[test]
                fn feature_not_visible() {
                  assert!(std::env::var("CARGO_FEATURE_SOME_FEATURE").is_err());
                  assert!(option_env!("CARGO_FEATURE_SOME_FEATURE").is_none());
                  assert!(std::env::var("CARGO_FEATURE_SOME_C++17_THING").is_err());
                  assert!(option_env!("CARGO_FEATURE_SOME_C++17_THING").is_none());
                  assert!(std::env::var("CARGO_FEATURE_ANOTHER_FEATURE").is_err());
                  assert!(option_env!("CARGO_FEATURE_ANOTHER_FEATURE").is_none());
                }
                fn main() {}
              '')
              (mkFile "build.rs" ''
                fn main() {
                  assert!(std::env::var("CARGO_FEATURE_SOME_FEATURE").is_ok());
                  assert!(option_env!("CARGO_FEATURE_SOME_FEATURE").is_none());
                  assert!(std::env::var("CARGO_FEATURE_SOME_C++17_THING").is_ok());
                  assert!(option_env!("CARGO_FEATURE_SOME_C++17_THING").is_none());
                  assert!(std::env::var("CARGO_FEATURE_ANOTHER_FEATURE").is_err());
                  assert!(option_env!("CARGO_FEATURE_ANOTHER_FEATURE").is_none());
                }
              '')
            ];
          };
          buildTests = true;
          expectedTestOutputs = [ "test feature_not_visible ... ok" ];
        };
        # Regression test for https://github.com/NixOS/nixpkgs/pull/88054
        # Build script output should be rewritten as valid env vars.
        buildScriptIncludeDirDeps =
          let
            depCrate = mkHostCrate {
              crateName = "bar";
              src = symlinkJoin {
                name = "build-script-and-include-dir-bar";
                paths = [
                  (mkFile "src/lib.rs" ''
                    fn main() { }
                  '')
                  (mkFile "build.rs" ''
                    use std::path::PathBuf;
                    fn main() { println!("cargo:include-dir={}/src", std::env::current_dir().unwrap_or(PathBuf::from(".")).to_str().unwrap()); }
                  '')
                ];
              };
            };
          in
          {
            crateName = "foo";
            src = symlinkJoin {
              name = "build-script-and-include-dir-foo";
              paths = [
                (mkFile "src/main.rs" ''
                  fn main() { }
                '')
                (mkFile "build.rs" ''
                  fn main() { assert!(std::env::var_os("DEP_BAR_INCLUDE_DIR").is_some()); }
                '')
              ];
            };
            buildDependencies = [ depCrate ];
            dependencies = [ depCrate ];
          };
        # Support new invocation prefix for build scripts `cargo::`
        # https://doc.rust-lang.org/cargo/reference/build-scripts.html#outputs-of-the-build-script
        buildScriptInvocationPrefix =
          let
            depCrate =
              buildRustCrate:
              mkCrate buildRustCrate {
                crateName = "bar";
                src = mkFile "build.rs" ''
                  fn main() {
                    // Old invocation prefix
                    // We likely won't see be mixing these syntaxes in the same build script in the wild.
                    println!("cargo:key_old=value_old");

                    // New invocation prefix
                    println!("cargo::metadata=key=value");
                    println!("cargo::metadata=key_complex=complex(value)");
                  }
                '';
              };
          in
          {
            crateName = "foo";
            src = symlinkJoin {
              name = "build-script-and-main-invocation-prefix";
              paths = [
                (mkFile "src/main.rs" ''
                  const BUILDFOO: &'static str = env!("BUILDFOO");

                  #[test]
                  fn build_foo_check() { assert!(BUILDFOO == "yes(check)"); }

                  fn main() { }
                '')
                (mkFile "build.rs" ''
                  use std::env;
                  fn main() {
                    assert!(env::var_os("DEP_BAR_KEY_OLD").expect("metadata key 'key_old' not set in dependency") == "value_old");
                    assert!(env::var_os("DEP_BAR_KEY").expect("metadata key 'key' not set in dependency") == "value");
                    assert!(env::var_os("DEP_BAR_KEY_COMPLEX").expect("metadata key 'key_complex' not set in dependency") == "complex(value)");

                    println!("cargo::rustc-env=BUILDFOO=yes(check)");
                  }
                '')
              ];
            };
            buildDependencies = [ (depCrate buildPackages.buildRustCrate) ];
            dependencies = [ (depCrate buildRustCrate) ];
            buildTests = true;
            expectedTestOutputs = [ "test build_foo_check ... ok" ];
          };
        # With targetCfgFromRustc, the build script gets
        # CARGO_CFG_TARGET_HAS_ATOMIC and CARGO_CFG_TARGET_FEATURE like with
        # cargo: rustc's cfg for the target, with the crate's flags.
        targetCfgFromRustc =
          let
            extraFeature =
              if stdenv.hostPlatform.isx86_64 then
                "avx2"
              else if stdenv.hostPlatform.isAarch64 then
                "sve"
              else
                null;
          in
          {
            targetCfgFromRustc = true;
            extraRustcOpts = lib.optional (extraFeature != null) "-C target-feature=+${extraFeature}";
            # rustc's values replace those that a crate override exported.
            preConfigure = ''
              export CARGO_CFG_TARGET_HAS_ATOMIC=from-override
              export CARGO_CFG_TARGET_FEATURE=from-override
            '';
            src = symlinkJoin {
              name = "target-cfg-from-rustc";
              paths = [
                (mkLib "src/lib.rs")
                (mkFile "build.rs" ''
                  use std::env;
                  fn main() {
                      let atomic = env::var("CARGO_CFG_TARGET_HAS_ATOMIC").unwrap();
                      assert!(atomic.split(',').any(|w| w == "ptr"), "{}", atomic);
                      let features = env::var("CARGO_CFG_TARGET_FEATURE").unwrap_or_default();
                      let has = |f: &str| features.split(',').any(|g| g == f);
                      assert!(!has("from-override"), "{}", features);
                      ${lib.optionalString (extraFeature != null) ''
                        assert!(has("${extraFeature}"), "{}", features);
                      ''}
                      // The build script runs on the target in a native build.
                      if env::var("TARGET") == env::var("HOST") {
                          assert_eq!(cfg!(target_feature = "sse2"), has("sse2"), "{}", features);
                          assert_eq!(cfg!(target_feature = "neon"), has("neon"), "{}", features);
                      }
                  }
                '')
              ];
            };
          };
        # Like cargo, the metadata of a build script reaches the build scripts
        # of the dependents named after the `links` key (here `baz-native`),
        # with the whole value without trailing whitespace; the last value of
        # a key wins. The names after the crate (`bar`) stay. A variable that
        # the dependent's environment already sets is kept. A `links` key may
        # start with a digit (`3d`).
        buildScriptMetadataLinks =
          let
            depCrate =
              buildRustCrate:
              mkCrate buildRustCrate {
                crateName = "bar";
                links = "baz-native";
                src = mkFile "build.rs" ''
                  fn main() {
                      println!("cargo:key=value");
                      println!("cargo::metadata=new-key=a=b");
                      println!("cargo:preset=from-dependency");
                      println!("cargo:quoted=-DX=\"a b\" '$HOME' \\ \t\x0b\x0c ");
                      println!("cargo:twice=first");
                      println!("cargo:twice=second");
                  }
                '';
              };
            digitCrate =
              buildRustCrate:
              mkCrate buildRustCrate {
                crateName = "qux";
                links = "3d";
                src = mkFile "build.rs" ''
                  fn main() {
                      println!("cargo:key=value");
                  }
                '';
              };
          in
          {
            crateName = "foo";
            src = symlinkJoin {
              name = "build-script-metadata-links";
              paths = [
                (mkFile "src/main.rs" "fn main() {}\n")
                (mkFile "build.rs" ''
                  use std::env;
                  fn main() {
                      assert_eq!(env::var("DEP_BAZ_NATIVE_KEY").as_deref(), Ok("value"));
                      assert_eq!(env::var("DEP_BAZ_NATIVE_NEW_KEY").as_deref(), Ok("a=b"));
                      assert_eq!(env::var("DEP_BAZ_NATIVE_PRESET").as_deref(), Ok("from-override"));
                      assert_eq!(env::var("DEP_BAZ_NATIVE_QUOTED").as_deref(), Ok(r#"-DX="a b" '$HOME' \"#));
                      assert_eq!(env::var("DEP_BAZ_NATIVE_TWICE").as_deref(), Ok("second"));
                      assert_eq!(env::var("DEP_BAR_KEY").as_deref(), Ok("value"));
                      assert_eq!(env::var("DEP_3D_KEY").as_deref(), Ok("value"));
                  }
                '')
              ];
            };
            preConfigure = ''
              export DEP_BAZ_NATIVE_PRESET=from-override
            '';
            buildDependencies = [
              (depCrate buildPackages.buildRustCrate)
              (digitCrate buildPackages.buildRustCrate)
            ];
            dependencies = [
              (depCrate buildRustCrate)
              (digitCrate buildRustCrate)
            ];
          };
        # A `links` key that gives no shell variable name is skipped (cargo
        # would pass DEP_GLIB_2.0_KEY); the names after the crate still work.
        buildScriptMetadataLinksNotAShellName =
          let
            depCrate =
              buildRustCrate:
              mkCrate buildRustCrate {
                crateName = "bar";
                links = "glib-2.0";
                src = mkFile "build.rs" ''
                  fn main() {
                      println!("cargo:key=value");
                  }
                '';
              };
          in
          {
            crateName = "foo";
            src = symlinkJoin {
              name = "build-script-metadata-links-not-a-shell-name";
              paths = [
                (mkFile "src/main.rs" "fn main() {}\n")
                (mkFile "build.rs" ''
                  fn main() {
                      assert_eq!(std::env::var("DEP_BAR_KEY").as_deref(), Ok("value"));
                  }
                '')
              ];
            };
            buildDependencies = [ (depCrate buildPackages.buildRustCrate) ];
            dependencies = [ (depCrate buildRustCrate) ];
          };
        # Regression test for https://github.com/NixOS/nixpkgs/issues/74071
        # Whenevever a build.rs file is generating files those should not be overlaid onto the actual source dir
        buildRsOutDirOverlay = {
          src = symlinkJoin {
            name = "buildrs-out-dir-overlay";
            paths = [
              (mkLib "src/lib.rs")
              (mkFile "build.rs" ''
                use std::env;
                use std::ffi::OsString;
                use std::fs;
                use std::path::Path;
                fn main() {
                  let out_dir = env::var_os("OUT_DIR").expect("OUT_DIR not set");
                  let out_file = Path::new(&out_dir).join("lib.rs");
                  fs::write(out_file, "invalid rust code!").expect("failed to write lib.rs");
                }
              '')
            ];
          };
        };
        # Regression test for https://github.com/NixOS/nixpkgs/pull/83379
        # link flag order should be preserved
        linkOrder = {
          src = symlinkJoin {
            name = "buildrs-out-dir-overlay";
            paths = [
              (mkFile "build.rs" ''
                fn main() {
                  // in the other order, linkage will fail
                  println!("cargo:rustc-link-lib=b");
                  println!("cargo:rustc-link-lib=a");
                }
              '')
              (mkFile "src/main.rs" ''
                extern "C" {
                  fn hello_world();
                }
                fn main() {
                  unsafe {
                    hello_world();
                  }
                }
              '')
            ];
          };
          buildInputs =
            let
              compile =
                name: text:
                let
                  src = writeTextFile {
                    name = "${name}-src.c";
                    inherit text;
                  };
                in
                runCommandCC name { } ''
                  mkdir -p $out/lib
                  # Note: On darwin (which defaults to clang) we have to add
                  # `-undefined dynamic_lookup` as otherwise the compilation fails.
                  $CC -shared \
                    ${lib.optionalString stdenv.hostPlatform.isDarwin "-undefined dynamic_lookup"} \
                    -o $out/lib/${name}${stdenv.hostPlatform.extensions.library} ${src}
                '';
              b = compile "libb" ''
                #include <stdio.h>

                void hello();

                void hello_world() {
                  hello();
                  printf(" world!\n");
                }
              '';
              a = compile "liba" ''
                #include <stdio.h>

                void hello() {
                  printf("hello");
                }
              '';
            in
            [
              a
              b
            ];
        };
        rustCargoTomlInSubDir = {
          # The "workspace_member" can be set to the sub directory with the crate to build.
          # By default ".", meaning the top level directory is assumed.
          # Using null will trigger a search.
          workspace_member = null;
          src = symlinkJoin {
            name = "find-cargo-toml";
            paths = [
              (mkCargoToml { name = "ignoreMe"; })
              (mkTestFileWithMain "src/main.rs" "ignore_main")

              (mkCargoToml {
                name = "rustCargoTomlInSubDir";
                path = "subdir/Cargo.toml";
              })
              (mkTestFileWithMain "subdir/src/main.rs" "src_main")
              (mkTestFile "subdir/tests/foo/main.rs" "tests_foo")
              (mkTestFile "subdir/tests/bar/main.rs" "tests_bar")
            ];
          };
          buildTests = true;
          expectedTestOutputs = [
            "test src_main ... ok"
            "test tests_foo ... ok"
            "test tests_bar ... ok"
          ];
        };

        rustCargoTomlInTopDir =
          let
            withoutCargoTomlSearch = removeAttrs rustCargoTomlInSubDir [ "workspace_member" ];
          in
          withoutCargoTomlSearch
          // {
            expectedTestOutputs = [
              "test ignore_main ... ok"
            ];
          };
        procMacroInPrelude = {
          procMacro = true;
          edition = "2018";
          src = symlinkJoin {
            name = "proc-macro-in-prelude";
            paths = [
              (mkFile "src/lib.rs" ''
                use proc_macro::TokenTree;
              '')
            ];
          };
        };
        # Default (null) inherits extraRustcOpts for proc-macros.
        procMacroExtraOptsInherit = {
          procMacro = true;
          edition = "2018";
          extraRustcOpts = [ "--cfg=target_only" ];
          src = mkFile "src/lib.rs" ''
            #[cfg(not(target_only))]
            compile_error!("extraRustcOpts not inherited by proc-macro");
            use proc_macro as _;
          '';
        };
        # When set, extraRustcOptsForProcMacro replaces extraRustcOpts
        # for proc-macro crates.
        procMacroExtraOptsOverride = {
          procMacro = true;
          edition = "2018";
          extraRustcOpts = [ "--cfg=target_only" ];
          extraRustcOptsForProcMacro = [ "--cfg=host_only" ];
          src = mkFile "src/lib.rs" ''
            #[cfg(target_only)]
            compile_error!("extraRustcOpts leaked into proc-macro");
            #[cfg(not(host_only))]
            compile_error!("extraRustcOptsForProcMacro not applied");
            use proc_macro as _;
          '';
        };
        # The `lints` attr mirrors Cargo.toml's `[lints]` table and is
        # translated to rustc `-A`/`-W`/`-D`/`-F` flags. Lower-priority
        # entries are emitted first so that higher-priority specific lints
        # can override them. Here `-D unused` (priority -1) is followed by
        # `-A dead_code` (default priority 0); the build only succeeds if
        # both flags reach rustc in that order.
        lintsPriority = {
          lints.rust = {
            unused = {
              level = "deny";
              priority = -1;
            };
            dead_code = "allow";
          };
          src = mkFile "src/lib.rs" ''
            #![allow(nonstandard_style)]
            fn dead() {}
            pub fn alive() {}
          '';
        };
        # With useClippy, the library and the binaries are compiled with
        # clippy-driver, which sets `--cfg clippy` unless lints are capped at
        # "allow". The binaries are built in new shells (by make), which need
        # RUSTC_DRIVER exported.
        useClippyLibAndBins = {
          useClippy = true;
          capLints = "warn";
          src = symlinkJoin {
            name = "use-clippy-lib-and-bins";
            paths =
              let
                notClippy = what: ''
                  #[cfg(not(clippy))]
                  compile_error!("${what} compiled with rustc instead of clippy-driver");
                '';
              in
              [
                (mkFile "src/lib.rs" (notClippy "library"))
                (mkFile "src/main.rs" (notClippy "src/main.rs" + "fn main() {}\n"))
                (mkFile "src/bin/other.rs" (notClippy "src/bin/other.rs" + "fn main() {}\n"))
              ];
          };
        };
        # The same for the test executables of the binaries.
        useClippyBinTests = {
          useClippy = true;
          capLints = "warn";
          buildTests = true;
          src = mkFile "src/main.rs" ''
            #[cfg(not(clippy))]
            compile_error!("compiled with rustc instead of clippy-driver");
            #[test]
            fn bin_test_with_clippy() {}
            fn main() {}
          '';
          expectedTestOutputs = [ "test bin_test_with_clippy ... ok" ];
        };
      };
      brotliCrates = (callPackage ./brotli-crates.nix { });
      rcgenCrates = callPackage ./rcgen-crates.nix {
        # Suppress deprecation warning
        buildRustCrate = null;
      };
      tests = lib.mapAttrs (
        key: value: mkTest (value // lib.optionalAttrs (!value ? crateName) { crateName = key; })
      ) cases;
    in
    tests
    // {

      crateBinWithPathOutputs = assertOutputs {
        name = "crateBinWithPath";
        crateArgs = {
          crateBin = [
            {
              name = "test_binary1";
              path = "src/foobar.rs";
            }
          ];
          src = mkBin "src/foobar.rs";
        };
        expectedFiles = [
          "./bin/test_binary1"
        ];
      };

      crateBinWithPathOutputsDebug = assertOutputs {
        name = "crateBinWithPath";
        crateArgs = {
          release = false;
          crateBin = [
            {
              name = "test_binary1";
              path = "src/foobar.rs";
            }
          ];
          src = mkBin "src/foobar.rs";
        };
        expectedFiles = [
          "./bin/test_binary1"
        ]
        ++ lib.optionals stdenv.hostPlatform.isDarwin [
          # On Darwin, the debug symbols are in a separate directory.
          "./bin/test_binary1.dSYM/Contents/Info.plist"
          "./bin/test_binary1.dSYM/Contents/Resources/DWARF/test_binary1"
          "./bin/test_binary1.dSYM/Contents/Resources/Relocations/${stdenv.hostPlatform.rust.platform.arch}/test_binary1.yml"
        ];
      };

      crateBinNoPath1Outputs = assertOutputs {
        name = "crateBinNoPath1";
        crateArgs = {
          crateBin = [ { name = "my-binary2"; } ];
          src = mkBin "src/my_binary2.rs";
        };
        expectedFiles = [
          "./bin/my-binary2"
        ];
      };

      crateLibOutputs = assertOutputs {
        name = "crateLib";
        output = "lib";
        crateArgs = {
          libName = "test_lib";
          type = [ "rlib" ];
          libPath = "src/lib.rs";
          src = mkLib "src/lib.rs";
        };
        expectedFiles = [
          "./nix-support/propagated-build-inputs"
          "./lib/libtest_lib.rlib"
          "./lib/link"
        ];
      };

      crateLibOutputsDebug = assertOutputs {
        name = "crateLib";
        output = "lib";
        crateArgs = {
          release = false;
          libName = "test_lib";
          type = [ "rlib" ];
          libPath = "src/lib.rs";
          src = mkLib "src/lib.rs";
        };
        expectedFiles = [
          "./nix-support/propagated-build-inputs"
          "./lib/libtest_lib.rlib"
          "./lib/link"
        ];
      };

      crateLibOutputsWasm32 = assertOutputs {
        name = "wasm32-crate-lib";
        output = "lib";
        mkCrate = mkCrate pkgsCross.wasm32-unknown-none.buildRustCrate;
        crateArgs = {
          libName = "test_lib";
          type = [ "cdylib" ];
          libPath = "src/lib.rs";
          src = mkLib "src/lib.rs";
        };
        expectedFiles = [
          "./nix-support/propagated-build-inputs"
          "./lib/test_lib.wasm"
          "./lib/link"
        ];
      };

      crateWasm32BinHyphens = assertOutputs {
        name = "wasm32-crate-bin-hyphens";
        mkCrate = mkCrate pkgsCross.wasm32-unknown-none.buildRustCrate;
        crateArgs = {
          crateName = "wasm32-crate-bin-hyphens";
          crateBin = [ { name = "wasm32-crate-bin-hyphens"; } ];
          src = mkBin "src/main.rs";
        };
        expectedFiles = [
          "./bin/wasm32-crate-bin-hyphens.wasm"
        ];
      };

      crateWasm32TargetEnv = assertOutputs {
        name = "gnu64-crate-target-env";
        mkCrate = mkCrate pkgsCross.wasm32-unknown-none.buildRustCrate;
        crateArgs = {
          crateName = "wasm32-crate-target-env";
          crateBin = [ { name = "wasm32-crate-target-env"; } ];
          src = symlinkJoin {
            name = "wasm32-crate-target-env-sources";
            paths = [
              (mkFile "build.rs" ''
                fn main() {
                  assert_eq!(std::env::var("CARGO_CFG_TARGET_ENV"), Ok("".to_string()));
                }
              '')
              (mkFile "src/main.rs" ''
                use std::env;
                #[cfg(target_env = "")]
                fn main() {
                  let name: String = env::args().nth(0).unwrap();
                  println!("executed {}", name);
                }
              '')
            ];
          };
        };
        expectedFiles = [
          "./bin/wasm32-crate-target-env.wasm"
        ];
      };

      crateGnu64TargetEnv = assertOutputs {
        name = "gnu64-crate-target-env";
        mkCrate = mkCrate pkgsCross.gnu64.buildRustCrate;
        crateArgs = {
          crateName = "gnu64-crate-target-env";
          crateBin = [ { name = "gnu64-crate-target-env"; } ];
          src = symlinkJoin {
            name = "gnu64-crate-target-env-sources";
            paths = [
              (mkFile "build.rs" ''
                fn main() {
                  assert_eq!(std::env::var("CARGO_CFG_TARGET_ENV"), Ok("gnu".to_string()));
                }
              '')
              (mkFile "src/main.rs" ''
                use std::env;
                #[cfg(target_env = "gnu")]
                fn main() {
                  let name: String = env::args().nth(0).unwrap();
                  println!("executed {}", name);
                }
              '')
            ];
          };
        };
        expectedFiles = [
          "./bin/gnu64-crate-target-env"
        ];
      };

      brotliTest =
        let
          pkg = brotliCrates.brotli_2_5_0 { };
        in
        runCommand "run-brotli-test-cmd"
          {
            nativeBuildInputs = [ pkg ];
          }
          (
            if stdenv.hostPlatform == stdenv.buildPlatform then
              ''
                ${pkg}/bin/brotli -c ${pkg}/bin/brotli > /dev/null && touch $out
              ''
            else
              ''
                test -x '${pkg}/bin/brotli' && touch $out
              ''
          );
      allocNoStdLibTest =
        let
          pkg = brotliCrates.alloc_no_stdlib_1_3_0 { };
        in
        runCommand "run-alloc-no-stdlib-test-cmd"
          {
            nativeBuildInputs = [ pkg ];
          }
          ''
            test -e ${pkg}/bin/example && touch $out
          '';
      brotliDecompressorTest =
        let
          pkg = brotliCrates.brotli_decompressor_1_3_1 { };
        in
        runCommand "run-brotli-decompressor-test-cmd"
          {
            nativeBuildInputs = [ pkg ];
          }
          ''
            test -e ${pkg}/bin/brotli-decompressor && touch $out
          '';

      # A `deny` lint from the lints table should actually fail the build.
      lintsDenyFails =
        let
          crate = mkHostCrate {
            crateName = "lintsDenyFails";
            lints.rust.dead_code = "deny";
            src = mkFile "src/lib.rs" ''
              fn dead() {}
              pub fn alive() {}
            '';
          };
          failed = testers.testBuildFailure crate;
        in
        runCommand "assert-lintsDenyFails" { inherit failed; } ''
          grep -q 'function .dead. is never used' "$failed/testBuildFailure.log"
          grep -q '\-D dead.code' "$failed/testBuildFailure.log"
          touch $out
        '';

      # `useClippy = true` plus a denied clippy lint should fail the build,
      # proving clippy-driver (not plain rustc) compiled the crate. The
      # `clippy::` prefix in the diagnostic is the fingerprint: rustc has no
      # such lint group.
      useClippyDenyFails =
        let
          crate = mkHostCrate {
            crateName = "useClippyDenyFails";
            useClippy = true;
            lints.clippy.eq_op = "deny";
            src = mkFile "src/lib.rs" ''
              pub fn check() -> bool {
                1 == 1
              }
            '';
          };
          failed = testers.testBuildFailure crate;
        in
        runCommand "assert-useClippyDenyFails" { inherit failed; } ''
          grep -q 'clippy::eq.op' "$failed/testBuildFailure.log"
          grep -q 'equal expressions' "$failed/testBuildFailure.log"
          touch $out
        '';

      # `useClippy = true` with the default `capLints` (which resolves to
      # `"allow"` when `lints` is empty) must still build: the cap silences
      # clippy lints just like rustc lints. Same source as the failing test
      # above — only the `lints` table differs.
      useClippyDefaultCapAllows = mkHostCrate {
        crateName = "useClippyDefaultCapAllows";
        useClippy = true;
        src = mkFile "src/lib.rs" ''
          pub fn check() -> bool {
            1 == 1
          }
        '';
      };

      # A library compiled by clippy-driver must produce an `.rlib` that a
      # plain-rustc dependent can link against and run. This is the property
      # that makes `useClippy` safe to flip per-crate.
      useClippyRlibLinkCompat =
        let
          libCrate = mkHostCrate {
            crateName = "clippylib";
            useClippy = true;
            src = mkFile "src/lib.rs" ''
              pub fn test() -> i32 {
                23
              }
            '';
          };
          binCrate = mkHostCrate {
            crateName = "clippybin";
            dependencies = [ libCrate ];
            src = mkBinExtern "src/main.rs" "clippylib";
          };
        in
        runCommand "run-useClippyRlibLinkCompat" { nativeBuildInputs = [ binCrate ]; } (
          if stdenv.hostPlatform == stdenv.buildPlatform then
            ''
              ${binCrate}/bin/clippybin && touch $out
            ''
          else
            ''
              test -x '${binCrate}/bin/clippybin' && touch $out
            ''
        );

      # An integration test of `testsWithoutHarness` is a program of its own,
      # compiled with `cfg(test)` like with cargo, with and without
      # `testKinds`; the others have libtest's harness.
      testsWithoutHarness =
        let
          crateWith =
            args:
            mkHostCrate (
              {
                crateName = "noharness";
                buildTests = true;
                testsWithoutHarness = [
                  "tests/no-harness.rs"
                  "tests/dir/main.rs"
                ];
                src = symlinkJoin {
                  name = "tests-without-harness";
                  paths = [
                    (mkLib "src/lib.rs")
                    (mkFile "tests/no-harness.rs" ''
                      fn main() {
                        println!("no-harness {}", cfg!(test));
                      }
                    '')
                    (mkFile "tests/dir/main.rs" ''
                      fn main() {
                        println!("dir {}", cfg!(test));
                      }
                    '')
                    (mkFile "tests/harness.rs" ''
                      #[test]
                      fn with_harness() {}
                    '')
                  ];
                };
              }
              // args
            );
        in
        runCommand "buildRustCrate-tests-without-harness" { } (
          lib.concatMapStrings
            (
              crate:
              if stdenv.hostPlatform == stdenv.buildPlatform then
                ''
                  ${crate}/tests/no-harness | grep -x 'no-harness true'
                  ${crate}/tests/dir | grep -x 'dir true'
                  ${crate}/tests/harness | grep 'test with_harness ... ok'
                ''
              else
                ''
                  test -x ${crate}/tests/no-harness
                ''
            )
            [
              (crateWith { })
              (crateWith { testKinds = [ "test" ]; })
            ]
          + "touch $out\n"
        );

      # With `buildTargets`, the examples and the benchmarks are built, with
      # the dev-dependencies, into `examples/` and `benches/`, named after
      # their targets: examples as executables or (with another `crateType`)
      # libraries, benchmarks with the default harness as test executables
      # (`--test`), the others as plain executables. Those whose required
      # features aren't enabled are left out, and so are the binaries, which
      # aren't among the `buildTargets`.
      inherit
        (
          let
            sharedLibrary = stdenv.hostPlatform.extensions.sharedLibrary;
            crate = mkHostCrate {
              crateName = "targets";
              features = [
                "also"
                "on"
              ];
              buildTargets = [
                "examples"
                "benches"
              ];
              devDependencies = [
                (mkHostCrate {
                  crateName = "targetsdevdep";
                  src = mkLib "src/lib.rs";
                })
              ];
              crateExamples = [
                {
                  name = "simple-example";
                  path = "examples/simple.rs";
                }
                {
                  name = "with_feature";
                  path = "examples/with_feature.rs";
                  # Not in the order of `features`.
                  requiredFeatures = [
                    "on"
                    "also"
                  ];
                }
                {
                  name = "without_feature";
                  path = "examples/without_feature.rs";
                  requiredFeatures = [ "off" ];
                }
                {
                  name = "plugin";
                  path = "examples/plugin/main.rs";
                  crateType = [ "cdylib" ];
                }
              ];
              crateBenches = [
                {
                  name = "harnessed";
                  path = "benches/harnessed.rs";
                }
                {
                  name = "plain";
                  path = "benches/plain.rs";
                  harness = false;
                }
              ];
              src = symlinkJoin {
                name = "build-targets";
                paths = [
                  (mkFile "src/lib.rs" ''
                    pub fn answer() -> i32 {
                      42
                    }
                  '')
                  (mkFile "src/main.rs" ''
                    compile_error!("a binary was built");
                  '')
                  (mkFile "examples/simple.rs" ''
                    fn main() {
                      println!("example {} {}", targets::answer(), targetsdevdep::test());
                    }
                  '')
                  (mkFile "examples/with_feature.rs" ''
                    fn main() {}
                  '')
                  (mkFile "examples/without_feature.rs" ''
                    compile_error!("an example without its required features was built");
                  '')
                  (mkFile "examples/plugin/main.rs" ''
                    #[no_mangle]
                    pub extern "C" fn plugin_answer() -> i32 {
                      targets::answer()
                    }
                  '')
                  (mkFile "benches/harnessed.rs" ''
                    #[test]
                    fn bench_answer() {
                      assert_eq!(targets::answer(), 42);
                    }
                  '')
                  (mkFile "benches/plain.rs" ''
                    fn main() {
                      println!("plain bench {}", targets::answer());
                    }
                  '')
                ];
              };
            };
          in
          {
            buildTargetsOutputs = assertOutputs {
              name = "buildTargets";
              mkCrate = _: crate;
              crateArgs = { };
              expectedFiles = [
                "./benches/harnessed"
                "./benches/plain"
                "./examples/libplugin${sharedLibrary}"
                "./examples/simple-example"
                "./examples/with_feature"
              ];
            };
            buildTargetsRun =
              runCommand "run-buildRustCrate-build-targets"
                {
                  nativeBuildInputs = [ crate ];
                }
                (
                  if stdenv.hostPlatform == stdenv.buildPlatform then
                    ''
                      ${crate}/examples/simple-example | grep -x 'example 42 23'
                      ${crate}/benches/harnessed | grep 'test bench_answer ... ok'
                      ${crate}/benches/plain | grep -x 'plain bench 42'
                      touch $out
                    ''
                  else
                    ''
                      test -x ${crate}/examples/simple-example
                      touch $out
                    ''
                );
          }
        )
        buildTargetsOutputs
        buildTargetsRun
        ;
      # Without examples, `examples/` is empty; the binaries are built with
      # "bins".
      buildTargetsEmpty =
        let
          crate = mkHostCrate {
            crateName = "notargets";
            buildTargets = [
              "bins"
              "examples"
            ];
            src = mkBin "src/main.rs";
          };
        in
        runCommand "buildRustCrate-build-targets-empty" { } ''
          test -d ${crate}/examples
          test -z "$(ls -A ${crate}/examples)"
          test ! -e ${crate}/benches
          test -x ${crate}/bin/notargets
          touch $out
        '';

      # With `checkOnly`, the crate's targets are only checked, like with
      # `cargo check`: the output has only their metadata, no libraries,
      # executables or object files. The build script still runs, the
      # dependencies are libraries as usual, and the binaries (also with a
      # `-` in their name, which build_bin renames) are checked against the
      # library's metadata. With useClippy and lints, clean code passes.
      checkOnlyOutputs = assertOutputs {
        name = "checkOnly";
        crateArgs = {
          crateName = "checkonly";
          checkOnly = true;
          useClippy = true;
          lints.clippy.all = "deny";
          dependencies = [
            (mkHostCrate {
              crateName = "checkonlydep";
              src = mkLib "src/lib.rs";
            })
          ];
          src = symlinkJoin {
            name = "check-only";
            paths = [
              (mkFile "build.rs" ''
                fn main() {
                  println!("cargo:rustc-cfg=from_build_rs");
                }
              '')
              (mkFile "src/lib.rs" ''
                #[cfg(not(from_build_rs))]
                compile_error!("the build script didn't run");
                pub fn answer() -> i32 {
                  checkonlydep::test()
                }
              '')
              (mkFile "src/main.rs" ''
                fn main() {
                  println!("{}", checkonly::answer());
                }
              '')
              (mkFile "src/bin/my-tool.rs" ''
                fn main() {
                  println!("{}", checkonly::answer());
                }
              '')
            ];
          };
        };
        expectedFiles = [
          "./bin/libcheckonly.rmeta"
          "./bin/libmy_tool.rmeta"
          "./lib/libcheckonly.rmeta"
        ];
      };

      # Proc-macro and cdylib crates are checked, too.
      checkOnlyProcMacroOutputs = assertOutputs {
        name = "checkOnlyProcMacro";
        crateArgs = {
          crateName = "checkonlymacro";
          checkOnly = true;
          procMacro = true;
          edition = "2021";
          src = mkFile "src/lib.rs" ''
            use proc_macro::TokenStream;
            #[proc_macro]
            pub fn same(input: TokenStream) -> TokenStream {
              input
            }
          '';
        };
        expectedFiles = [ "./lib/libcheckonlymacro.rmeta" ];
      };
      checkOnlyCdylibOutputs = assertOutputs {
        name = "checkOnlyCdylib";
        crateArgs = {
          crateName = "checkonlycdylib";
          checkOnly = true;
          type = [
            "lib"
            "cdylib"
          ];
          src = mkLib "src/lib.rs";
        };
        expectedFiles = [ "./lib/libcheckonlycdylib.rmeta" ];
      };

      # With `buildTests`, the test executables are checked: the library's
      # (whose metadata doesn't replace the library's), the binaries' and the
      # integration tests, which see CARGO_BIN_EXE_<name>. The same with
      # `testKinds`, which checks the integration tests in parallel.
      inherit
        (
          let
            crateArgs = {
              crateName = "checkonly";
              checkOnly = true;
              buildTests = true;
              src = symlinkJoin {
                name = "check-only-tests";
                paths = [
                  (mkFile "src/lib.rs" ''
                    pub fn answer() -> i32 {
                      42
                    }
                    #[test]
                    fn lib_test() {
                      assert_eq!(answer(), 42);
                    }
                  '')
                  (mkFile "src/main.rs" ''
                    fn main() {
                      println!("{}", checkonly::answer());
                    }
                    #[test]
                    fn bin_test() {
                      assert_eq!(checkonly::answer(), 42);
                    }
                  '')
                  (mkFile "tests/integ-test.rs" ''
                    #[test]
                    fn integ_test() {
                      let _ = env!("CARGO_BIN_EXE_checkonly");
                      assert_eq!(checkonly::answer(), 42);
                    }
                  '')
                ];
              };
            };
            expectedFiles = [
              "./bin/libcheckonly.rmeta"
              "./bin/libinteg_test.rmeta"
              "./cargo-bin-exe/libcheckonly.rmeta"
              "./lib/libcheckonly-test.rmeta"
              "./lib/libcheckonly.rmeta"
            ];
          in
          {
            checkOnlyTestsOutputs = assertOutputs {
              name = "checkOnlyTests";
              inherit crateArgs expectedFiles;
            };
            checkOnlyTestKindsOutputs = assertOutputs {
              name = "checkOnlyTestKinds";
              crateArgs = crateArgs // {
                testKinds = [
                  "lib"
                  "bin"
                  "test"
                ];
              };
              inherit expectedFiles;
            };
          }
        )
        checkOnlyTestsOutputs
        checkOnlyTestKindsOutputs
        ;

      # The binaries and the integration tests of a proc-macro package can use
      # its macro, which is only a dynamic library, also with `testKinds`, and
      # with `checkOnly`, where the macro is compiled for them.
      inherit
        (
          let
            crateArgs = {
              crateName = "own-proc-macro";
              procMacro = true;
              edition = "2021";
              src = symlinkJoin {
                name = "own-proc-macro-src";
                paths = [
                  (mkFile "src/lib.rs" ''
                    use proc_macro::TokenStream;
                    #[proc_macro]
                    pub fn answer(_input: TokenStream) -> TokenStream {
                      "42".parse().unwrap()
                    }
                    #[test]
                    fn lib_test() {}
                  '')
                  (mkFile "src/main.rs" ''
                    fn main() {
                      println!("{}", own_proc_macro::answer!());
                    }
                    #[test]
                    fn bin_test() {
                      assert_eq!(own_proc_macro::answer!(), 42);
                    }
                  '')
                  (mkFile "tests/integ.rs" ''
                    #[test]
                    fn integ_test() {
                      assert_eq!(own_proc_macro::answer!(), 42);
                    }
                  '')
                ];
              };
            };
            testKinds = [
              "lib"
              "bin"
              "test"
            ];
            checkOnlyTests = {
              crateArgs = crateArgs // {
                checkOnly = true;
                buildTests = true;
              };
              expectedFiles = [
                "./bin/libinteg.rmeta"
                "./bin/libown_proc_macro.rmeta"
                "./cargo-bin-exe/libown_proc_macro.rmeta"
                "./lib/libown_proc_macro-test.rmeta"
                "./lib/libown_proc_macro.rmeta"
              ];
            };
          in
          {
            ownProcMacro =
              let
                run = args: mkHostCrate (crateArgs // args);
                tests = run { buildTests = true; };
                testsOfKinds = run {
                  buildTests = true;
                  inherit testKinds;
                };
              in
              runCommand "run-ownProcMacro" { } ''
                ${run { }}/bin/own-proc-macro | tee $out
                grep -qx 42 $out
                for tests in ${tests} ${testsOfKinds}; do
                  $tests/tests/integ | tee -a $out
                  $tests/tests/own-proc-macro | tee -a $out
                done
                [ "$(grep -c 'test integ_test ... ok' $out)" = 2 ]
                [ "$(grep -c 'test bin_test ... ok' $out)" = 2 ]
              '';
            ownProcMacroCheckOnly = assertOutputs {
              name = "ownProcMacroCheckOnly";
              crateArgs = crateArgs // {
                checkOnly = true;
              };
              expectedFiles = [
                "./bin/libown_proc_macro.rmeta"
                "./lib/libown_proc_macro.rmeta"
              ];
            };
            ownProcMacroCheckOnlyTests = assertOutputs (
              checkOnlyTests // { name = "ownProcMacroCheckOnlyTests"; }
            );
            ownProcMacroCheckOnlyClippy = assertOutputs {
              name = "ownProcMacroCheckOnlyClippy";
              crateArgs = checkOnlyTests.crateArgs // {
                useClippy = true;
                inherit testKinds;
                # Reported only once, so not for the compiled macro.
                lints.rust.warnings = "deny";
              };
              inherit (checkOnlyTests) expectedFiles;
            };
          }
        )
        ownProcMacro
        ownProcMacroCheckOnly
        ownProcMacroCheckOnlyTests
        ownProcMacroCheckOnlyClippy
        ;

      # A denied clippy lint in a binary still fails a `checkOnly` build: the
      # binaries are checked with clippy-driver, too.
      checkOnlyUseClippyDenyFails =
        let
          crate = mkHostCrate {
            crateName = "checkOnlyUseClippyDenyFails";
            checkOnly = true;
            useClippy = true;
            lints.clippy.eq_op = "deny";
            src = mkFile "src/main.rs" ''
              fn main() {
                println!("{}", 1 == 1);
              }
            '';
          };
          failed = testers.testBuildFailure crate;
        in
        runCommand "assert-checkOnlyUseClippyDenyFails" { inherit failed; } ''
          grep -q 'clippy::eq.op' "$failed/testBuildFailure.log"
          grep -q 'equal expressions' "$failed/testBuildFailure.log"
          touch $out
        '';

      # The `doctest` output of a test build runs the library's documentation
      # tests with what they need from the build: dependencies including
      # dev-dependencies, features, the edition, and the `--cfg`s, `OUT_DIR`,
      # environment variables and link flags of the build script (also those
      # with paths into the build directory), and the libraries of
      # `buildInputs`.
      rustLibDoctests =
        let
          devDep = mkHostCrate {
            crateName = "doctest-dev-dep";
            src = mkLib "src/lib.rs";
          };
          # rustdoc expands a proc-macro crate as one.
          procMacro = mkHostCrate {
            crateName = "doctests-proc-macro";
            procMacro = true;
            edition = "2021";
            buildTests = true;
            buildDoctests = true;
            src = mkFile "src/lib.rs" ''
              //! ```
              //! #[doctests_proc_macro::nothing]
              //! fn f() {}
              //! ```

              use proc_macro::TokenStream;

              #[proc_macro_attribute]
              pub fn nothing(_attr: TokenStream, item: TokenStream) -> TokenStream {
                  item
              }
            '';
          };
          crate = mkHostCrate {
            crateName = "doctests";
            edition = "2021";
            features = [ "foo" ];
            devDependencies = [ devDep ];
            buildInputs = [ zlib ];
            buildTests = true;
            buildDoctests = true;
            src = symlinkJoin {
              name = "doctests-src";
              paths = [
                (mkFile "build.rs" ''
                  fn main() {
                      let out_dir = std::env::var("OUT_DIR").unwrap();
                      std::fs::write(
                          format!("{out_dir}/generated.rs"),
                          "pub fn generated() -> i32 { 42 }",
                      )
                      .unwrap();
                      println!("cargo:rustc-cfg=has_generated");
                      println!("cargo:rustc-env=DOCTESTS_ENV=from build.rs");
                      println!("cargo:rustc-env=GENERATED_RS={out_dir}/generated.rs");
                      let manifest_dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
                      println!("cargo:rustc-link-search=native={manifest_dir}");
                      println!("cargo:rustc-link-arg=-L{manifest_dir}");
                  }
                '')
                (mkFile "src/lib.rs" ''
                  //! ```
                  //! assert_eq!(doctests::test(), 23);
                  //! assert_eq!(doctests::generated(), 42);
                  //! assert_eq!(doctest_dev_dep::test(), 23);
                  //! assert_eq!(env!("DOCTESTS_ENV"), "from build.rs");
                  //! assert!(cfg!(feature = "foo"));
                  //! ```
                  //!
                  //! ```compile_fail
                  //! let x: i32 = "not a number";
                  //! ```
                  //!
                  //! ```no_run
                  //! loop {}
                  //! ```

                  include!(env!("GENERATED_RS"));

                  #[link(name = "z")]
                  extern "C" {
                      fn zlibVersion() -> *const std::os::raw::c_char;
                  }

                  /// ```
                  /// assert!(!doctests::zlib_version().is_empty());
                  /// ```
                  pub fn zlib_version() -> String {
                      unsafe { std::ffi::CStr::from_ptr(zlibVersion()) }
                          .to_string_lossy()
                          .into_owned()
                  }

                  #[cfg(has_generated)]
                  pub fn test() -> i32 {
                      23
                  }

                  /// ```
                  /// panic!("filtered out with --skip");
                  /// ```
                  pub fn skipped() {}
                '')
              ];
            };
          };
        in
        runCommand "run-buildRustCrate-doctests" { } (
          if stdenv.hostPlatform == stdenv.buildPlatform then
            ''
              ${crate.doctest}/bin/run-doctests --test-args --skip=skipped 2>&1 | tee $out
              grep 'test src/lib.rs - (line 9) - compile fail ... ok' $out
              grep 'test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 1 filtered out' $out
              ${procMacro.doctest}/bin/run-doctests 2>&1 | tee -a $out
              grep 'test result: ok. 1 passed' $out
            ''
          else
            ''
              test -x ${crate.doctest}/bin/run-doctests
              test -x ${procMacro.doctest}/bin/run-doctests
              touch $out
            ''
        );

      # Documentation tests of a library whose build script links native
      # libraries (https://github.com/nix-community/crate2nix/issues/595):
      # rustdoc has no `-l`, the tests link with them via the library, which
      # records them. The other link flags are passed on.
      rustLibDoctestsNativeLibs =
        let
          crate = mkHostCrate {
            crateName = "doctests-native-libs";
            edition = "2021";
            buildInputs = [ zlib ];
            # Also in one word.
            extraLinkFlags = [ "-lz" ];
            buildTests = true;
            buildDoctests = true;
            src = symlinkJoin {
              name = "doctests-native-libs-src";
              paths = [
                (mkFile "build.rs" ''
                  use std::{env, fs, process::Command};

                  fn main() {
                      let out_dir = env::var("OUT_DIR").unwrap();
                      let run = |tool: &str, args: &[&str]| {
                          let mut command = Command::new(env::var(tool).unwrap());
                          assert!(command.args(args).current_dir(&out_dir).status().unwrap().success());
                      };
                      for (name, value) in [("bundled", 1), ("separate", 2), ("from_flags", 3), ("arg", 4)] {
                          let source = format!("int doctests_{name}(void) {{ return {value}; }}");
                          fs::write(format!("{out_dir}/{name}.c"), source).unwrap();
                          run("CC", &["-c", &format!("{name}.c"), "-o", &format!("{name}.o")]);
                          run("AR", &["rcs", &format!("lib{name}.a"), &format!("{name}.o")]);
                      }
                      println!("cargo:rustc-link-search=native={out_dir}");
                      // Part of the library's rlib.
                      println!("cargo:rustc-link-lib=static=bundled");
                      // Only found with the `-L` above when linking the tests.
                      println!("cargo:rustc-link-lib=static:-bundle=separate");
                      println!("cargo:rustc-flags=-l static=from_flags");
                      // Shared, from `buildInputs`.
                      println!("cargo:rustc-link-lib=dylib=z");
                      // Not recorded in the library, only passed to the linker.
                      println!("cargo:rustc-link-arg=-L{out_dir}");
                      println!("cargo:rustc-link-arg=-larg");
                  }
                '')
                (mkFile "src/lib.rs" ''
                  use std::os::raw::{c_char, c_int};

                  extern "C" {
                      fn doctests_bundled() -> c_int;
                      fn doctests_separate() -> c_int;
                      fn doctests_from_flags() -> c_int;
                      fn zlibVersion() -> *const c_char;
                  }

                  /// ```
                  /// assert_eq!(doctests_native_libs::native(), [1, 2, 3]);
                  /// assert!(doctests_native_libs::has_zlib());
                  /// ```
                  pub fn native() -> [i32; 3] {
                      unsafe { [doctests_bundled(), doctests_separate(), doctests_from_flags()] }
                  }

                  pub fn has_zlib() -> bool {
                      unsafe { !zlibVersion().is_null() }
                  }

                  /// ```
                  /// extern "C" {
                  ///     fn doctests_arg() -> std::os::raw::c_int;
                  /// }
                  /// assert_eq!(unsafe { doctests_arg() }, 4);
                  /// ```
                  pub fn link_arg() {}
                '')
              ];
            };
          };
        in
        runCommand "run-buildRustCrate-doctests-native-libs" { } (
          if stdenv.hostPlatform == stdenv.buildPlatform then
            ''
              ${crate.doctest}/bin/run-doctests 2>&1 | tee $out
              grep 'test result: ok. 2 passed; 0 failed' $out
            ''
          else
            ''
              test -x ${crate.doctest}/bin/run-doctests
              touch $out
            ''
        );

      # Like cargo, CARGO_CRATE_NAME is the name of the target being compiled
      # (or documented), whether it is unset or the library's name before. A
      # value that was set explicitly, i.e. another one, is kept for all
      # targets.
      cargoCrateName =
        let
          show = kind: ''println!("${kind}=[{}]", env!("CARGO_CRATE_NAME"));'';
          mkExe =
            path: kind:
            mkFile path ''
              #![doc = concat!("${kind}=[", env!("CARGO_CRATE_NAME"), "]")]
              fn main() {
                ${show kind}
              }
              #[test]
              fn show() {
                ${show "${kind}-test"}
              }
            '';
          mkIntegrationTest =
            path: kind:
            mkFile path ''
              #[test]
              fn show() {
                println!("lib=[{}]", my_api::NAME);
                println!("build-script=[{}]", my_api::BUILD_SCRIPT_NAME);
                ${show kind}
              }
            '';
          crateArgs = {
            crateName = "my-api";
            libName = "my_api";
            edition = "2021";
            crateBin = [
              {
                name = "my-api";
                path = "src/main.rs";
              }
              {
                name = "extra-tool";
                path = "src/bin/extra-tool.rs";
              }
            ];
            crateExamples = [
              {
                name = "my-ex";
                path = "examples/my-ex.rs";
              }
              {
                name = "my-dylib";
                path = "examples/my-dylib.rs";
                crateType = [ "cdylib" ];
              }
            ];
            crateBenches = [
              {
                name = "my-bench";
                path = "benches/my-bench.rs";
              }
            ];
            src = symlinkJoin {
              name = "cargo-crate-name-src";
              paths = [
                (mkFile "build.rs" ''
                  fn main() {
                    println!("cargo:rustc-env=BUILD_SCRIPT_NAME={}", env!("CARGO_CRATE_NAME"));
                    if let Ok(name) = std::env::var("RUSTC_ENV_CRATE_NAME") {
                      println!("cargo:rustc-env=CARGO_CRATE_NAME={}", name);
                    }
                  }
                '')
                (mkFile "src/lib.rs" ''
                  #![doc = concat!("lib=[", env!("CARGO_CRATE_NAME"), "]")]
                  pub const NAME: &str = env!("CARGO_CRATE_NAME");
                  pub const BUILD_SCRIPT_NAME: &str = env!("BUILD_SCRIPT_NAME");
                  #[test]
                  fn show() {
                    ${show "lib-test"}
                  }
                '')
                (mkExe "src/main.rs" "bin")
                (mkExe "src/bin/extra-tool.rs" "extra-bin")
                (mkExe "examples/my-ex.rs" "example")
                (mkFile "examples/my-dylib.rs" ''
                  #[no_mangle]
                  pub static CRATE_NAME: &str = concat!("example-lib=[", env!("CARGO_CRATE_NAME"), "]");
                '')
                (mkExe "benches/my-bench.rs" "bench")
                (mkIntegrationTest "tests/it-flat.rs" "integration")
                (mkIntegrationTest "tests/it-dir/main.rs" "integration-dir")
              ];
            };
          };
          names = {
            lib = "my_api";
            lib-test = "my_api";
            build-script = "build_script_build";
            bin = "my_api";
            bin-test = "my_api";
            extra-bin = "extra_tool";
            extra-bin-test = "extra_tool";
            example = "my_ex";
            example-lib = "my_dylib";
            bench-test = "my_bench";
            integration = "it_flat";
            integration-dir = "it_dir";
          };
          docs = [
            "lib"
            "bin"
            "extra-bin"
          ];
          check =
            {
              args ? { },
              expected ? names,
            }:
            let
              crate = mkHostCrate (crateArgs // args);
              tests = crate.override { buildTests = true; };
              testsOfKinds = crate.override {
                buildTests = true;
                testKinds = [
                  "lib"
                  "bin"
                  "test"
                ];
              };
              targets = crate.override {
                buildTargets = [
                  "examples"
                  "benches"
                ];
              };
              doc = crate.override { rustdocOf = crate; };
              expect = file: kind: ''
                grep -qxF ${lib.escapeShellArg "${kind}=[${expected.${kind}}]"} ${file} || {
                  echo "${file}: expected" ${lib.escapeShellArg "${kind}=[${expected.${kind}}]"}
                  cat ${file}
                  exit 1
                }
              '';
            in
            ''
              for exe in ${crate}/bin/* ${targets}/examples/my-ex; do
                $exe >> run.log
              done
              grep -aoE 'example-lib=\[[^]]*\]' ${targets}/examples/libmy_dylib* >> run.log
              for tests in ${tests} ${testsOfKinds}; do
                cp run.log tests.log
                for exe in $tests/tests/* ${targets}/benches/*; do
                  $exe --nocapture >> all.log
                done
                grep -oE '[a-z-]+=\[[^]]*\]' all.log >> tests.log
                rm all.log
                ${lib.concatMapStrings (expect "tests.log") (builtins.attrNames expected)}
              done
              # Separately: cargo and rustdoc keep only the library's page of a
              # binary with the same name.
              ${doc}/bin/run-rustdoc --out-dir doc-lib --lib
              ${doc}/bin/run-rustdoc --out-dir doc-bins --bins
              grep -rhoE '[a-z-]+=\[[^]]*\]' doc-lib doc-bins > doc.log
              ${lib.concatMapStrings (expect "doc.log") docs}
              rm -r *.log doc-lib doc-bins
            '';
          all = lib.mapAttrs (_: _: "set explicitly") names;
        in
        runCommand "run-buildRustCrate-cargoCrateName" { } (
          if stdenv.hostPlatform == stdenv.buildPlatform then
            ''
              ${check { }}
              # As crate2nix sets it, for nixpkgs' buildRustCrate.
              ${check { args.CARGO_CRATE_NAME = "my_api"; }}
              ${check {
                args.CARGO_CRATE_NAME = "set explicitly";
                expected = all;
              }}
              ${check {
                args.preConfigure = ''
                  export CARGO_CRATE_NAME="set explicitly"
                '';
                expected = all;
              }}
              # By the build script, for the other targets.
              ${check {
                args.RUSTC_ENV_CRATE_NAME = "set explicitly";
                expected = all // {
                  inherit (names) build-script;
                };
              }}
              touch $out
            ''
          else
            "touch $out"
        );
      # Of the output of a build script, only the lines for cargo are installed,
      # but all are in the build log. The log of autoconf's configure in OUT_DIR
      # is emptied. Both would make the build irreproducible. Neither a read-only
      # log, nor a link to one, nor a missing OUT_DIR is a problem.
      buildScriptReproducibleOutputs =
        let
          crate = mkHostCrate {
            crateName = "build-script-log";
            src = symlinkJoin {
              name = "build-script-log-src";
              paths = [
                (mkFile "build.rs" ''
                  use std::{env, fs, os::unix::fs::PermissionsExt, path::PathBuf, time::SystemTime};

                  fn main() {
                      let now = format!("{:?}", SystemTime::now());
                      let out = PathBuf::from(env::var("OUT_DIR").unwrap());
                      fs::create_dir_all(out.join("build")).unwrap();
                      fs::create_dir_all(out.join("own")).unwrap();
                      let header = "This file contains any messages produced by compilers while\n\
                                    running configure, to aid debugging if configure makes a mistake.";
                      fs::write(out.join("build/config.log"), format!("{header}\n{now}\n")).unwrap();
                      fs::write(out.join("own/config.log"), "not of autoconf\n").unwrap();
                      let log = out.join("build/config.log");
                      fs::set_permissions(&log, fs::Permissions::from_mode(0o444)).unwrap();
                      std::os::unix::fs::symlink("build/config.log", out.join("link.log")).unwrap();
                      println!("running at {now}");
                      println!("cargo:rustc-cfg=single_colon");
                      println!("  cargo:indented={now}");
                      println!("cargo::rustc-env=DOUBLE_COLON=yes");
                      println!("cargo:warning=a warning");
                      print!("last line");
                  }
                '')
                (mkFile "src/lib.rs" ''
                  #[cfg(not(single_colon))]
                  compile_error!("no cfg");
                  pub const VALUE: &str = env!("DOUBLE_COLON");
                '')
              ];
            };
            preConfigure = ''
              exec 3>&1 > configure.log
              configureLog=$PWD/configure.log
            '';
            postConfigure = ''
              exec >&3 3>&-
              cat "$configureLog"
            '';
            postInstall = ''
              cp "$configureLog" $out/configure.log
            '';
          };
          lib' = "${crate.lib}/lib";
          withoutOutDir = mkHostCrate {
            crateName = "without-out-dir";
            src = symlinkJoin {
              name = "without-out-dir-src";
              paths = [
                (mkFile "build.rs" ''
                  fn main() {
                      std::fs::remove_dir(std::env::var("OUT_DIR").unwrap()).unwrap();
                  }
                '')
                (mkFile "src/lib.rs" "")
              ];
            };
          };
        in
        runCommand "run-buildRustCrate-buildScriptReproducibleOutputs" { } ''
          diff -u - ${lib'}/build-script-log.opt <<EOF
          cargo:rustc-cfg=single_colon
          cargo::rustc-env=DOUBLE_COLON=yes
          cargo:warning=a warning
          EOF
          test -e ${lib'}/build-script-log.out/link.log
          test ! -s ${lib'}/build-script-log.out/build/config.log
          test -s ${lib'}/build-script-log.out/own/config.log
          test -e ${withoutOutDir}
          for line in "running at " "  cargo:indented=" "cargo:rustc-cfg=single_colon" "last line"; do
            grep -F -- "$line" ${crate}/configure.log
          done
          touch $out
        '';
      # The libraries and linker flags of all dependencies are linked at once.
      # Proc-macros are also installed without the hash in the file name, so two
      # versions of one have a file of the same name: the last one wins. The
      # crate can have directories `deps` and `buildDeps` of its own.
      linkDependencies =
        let
          macro =
            crateVersion:
            mkHostCrate {
              crateName = "same-name-macro";
              version = crateVersion;
              procMacro = true;
              edition = "2021";
              src = symlinkJoin {
                name = "same-name-macro-src";
                paths = [
                  (mkCargoToml {
                    name = "same-name-macro";
                    inherit crateVersion;
                  })
                  (mkFile "src/lib.rs" ''
                    #[proc_macro]
                    pub fn version(_: proc_macro::TokenStream) -> proc_macro::TokenStream {
                        "\"${crateVersion}\"".parse().unwrap()
                    }
                  '')
                ];
              };
            };
          macro1 = macro "1.0.0";
          macro2 = macro "2.0.0";
          native =
            name:
            mkHostCrate {
              crateName = name;
              src = symlinkJoin {
                name = "${name}-src";
                paths = [
                  (mkCargoToml { inherit name; })
                  (mkFile "src/lib.rs" "")
                  (mkFile "build.rs" ''
                    fn main() {
                        println!("cargo:rustc-link-search=native=/${name}");
                        println!("cargo:rustc-link-search=native=/shared");
                    }
                  '')
                ];
              };
            };
          dependencies = [
            macro1
            macro2
            (native "native-a")
            (native "native-b")
          ];
          crate = mkHostCrate {
            crateName = "link-dependencies";
            edition = "2021";
            inherit dependencies;
            buildDependencies = dependencies;
            crateRenames."same-name-macro" = [
              {
                version = "1.0.0";
                rename = "macro1";
              }
              {
                version = "2.0.0";
                rename = "macro2";
              }
            ];
            src = symlinkJoin {
              name = "link-dependencies-src";
              paths = [
                (mkCargoToml { name = "link-dependencies"; })
                (mkFile "deps/file" "")
                (mkFile "buildDeps/file" "")
                (mkFile "build.rs" ''
                  fn main() {
                      assert_eq!((macro1::version!(), macro2::version!()), ("1.0.0", "2.0.0"));
                  }
                '')
                (mkFile "src/main.rs" ''
                  fn main() {
                      println!("{} {}", macro1::version!(), macro2::version!());
                  }
                '')
              ];
            };
            postInstall = ''
              for dir in deps buildDeps; do
                mkdir $out/$dir
                cp -P target/$dir/* $out/$dir
              done
              cp target/link.final target/link.build $out
            '';
          };
          ext = stdenv.hostPlatform.extensions.sharedLibrary;
        in
        runCommand "run-buildRustCrate-linkDependencies" { } ''
          test "$(${crate}/bin/link-dependencies)" = "1.0.0 2.0.0"
          for dir in deps buildDeps; do
            # Each macro with its hash, one without, and the two libraries.
            test "$(ls ${crate}/$dir | wc -l)" = 5
            test "$(readlink ${crate}/$dir/libsame_name_macro${ext})" = ${macro2.lib}/lib/libsame_name_macro${ext}
            test -z "$(find ${crate}/$dir -xtype l)"
          done
          for file in link.final link.build; do
            for name in native-a native-b shared; do
              test "$(grep -c "native=/$name$" ${crate}/$file)" = 1
            done
          done
          touch $out
        '';
      # With `rustdocOf`, the derivation doesn't compile the crate but
      # installs bin/run-rustdoc, which documents it like `cargo doc`, with
      # the dependencies, features, edition and the output of the build
      # script of the build (`--cfg`s, `cargo:rustc-env`, OUT_DIR), without
      # running it again; the binaries against the library of the build,
      # those with `doc = false` left out. Several crates documented into
      # one directory link to each other.
      rustdocOf =
        let
          dep = mkHostCrate {
            crateName = "rustdoc-dep";
            src = mkFile "src/lib.rs" ''
              //! A dependency.

              /// A type of the dependency.
              pub struct DepType;
            '';
          };
          procMacro = mkHostCrate {
            crateName = "rustdoc-proc-macro";
            procMacro = true;
            edition = "2021";
            src = mkFile "src/lib.rs" ''
              //! A proc-macro.
              use proc_macro::TokenStream;

              /// Leaves the item as it is.
              #[proc_macro_attribute]
              pub fn nothing(_attr: TokenStream, item: TokenStream) -> TokenStream {
                  item
              }
            '';
          };
          build = mkHostCrate {
            crateName = "rustdoc-crate";
            edition = "2021";
            features = [ "foo" ];
            dependencies = [
              dep
              procMacro
            ];
            crateBin = [
              { name = "documented-bin"; }
              {
                name = "undocumented-bin";
                doc = false;
              }
            ];
            src = symlinkJoin {
              name = "rustdoc-src";
              paths = [
                (mkFile "build.rs" ''
                  fn main() {
                      let out_dir = std::env::var("OUT_DIR").unwrap();
                      std::fs::write(
                          format!("{out_dir}/generated.rs"),
                          "/// Generated by the build script.\npub fn generated() -> i32 { 42 }",
                      )
                      .unwrap();
                      println!("cargo:rustc-cfg=has_generated");
                      println!("cargo:rustc-env=GENERATED_RS={out_dir}/generated.rs");
                  }
                '')
                (mkFile "src/lib.rs" ''
                  //! The crate, see [`rustdoc_dep::DepType`].

                  include!(env!("GENERATED_RS"));
                  const _: &str = include_str!(concat!(env!("OUT_DIR"), "/generated.rs"));

                  /// Only with the build script's `--cfg`.
                  #[cfg(has_generated)]
                  pub fn with_cfg() {}

                  /// Only with the feature.
                  #[cfg(feature = "foo")]
                  #[rustdoc_proc_macro::nothing]
                  pub fn with_feature() {}

                  /// Uses the dependency.
                  pub fn dep() -> rustdoc_dep::DepType {
                      rustdoc_dep::DepType
                  }
                '')
                (mkFile "src/bin/documented-bin.rs" ''
                  //! A binary.
                  fn main() {
                      rustdoc_crate::dep();
                  }
                '')
                (mkFile "src/bin/undocumented-bin.rs" "fn main() {}")
              ];
            };
          };
          docs = c: c.override { rustdocOf = c; };
        in
        runCommand "run-buildRustCrate-rustdocOf" { } ''
          ${docs dep}/bin/run-rustdoc --out-dir $out
          ${docs procMacro}/bin/run-rustdoc --out-dir $out
          ${docs build}/bin/run-rustdoc --out-dir $out -- -Dwarnings
          test -e $out/rustdoc_dep/struct.DepType.html
          test -e $out/rustdoc_proc_macro/attr.nothing.html
          test -e $out/rustdoc_crate/fn.generated.html
          test -e $out/rustdoc_crate/fn.with_cfg.html
          test -e $out/rustdoc_crate/fn.with_feature.html
          test -e $out/documented_bin/index.html
          test ! -e $out/undocumented_bin
          # The link to the dependency, documented into the same directory.
          grep -q '../rustdoc_dep/struct.DepType.html' $out/rustdoc_crate/index.html
          # The build isn't compiled again.
          test ! -e ${docs build}/lib
          test -x ${docs build}/bin/run-rustdoc
        '';

      rcgenTest =
        let
          pkg = rcgenCrates.rootCrate.build;
        in
        runCommand "run-rcgen-test-cmd"
          {
            nativeBuildInputs = [ pkg ];
          }
          (
            if stdenv.hostPlatform == stdenv.buildPlatform then
              ''
                ${pkg}/bin/rcgen && touch $out
              ''
            else
              ''
                test -x '${pkg}/bin/rcgen' && touch $out
              ''
          );

      # Test that propagatedBuildInputs declared in a crate override are
      # collected by completePropagatedBuildInputs and propagate transitively
      # to all crates that depend on it.
      propagatedBuildInputsTest =
        let
          fakeNativeLib = runCommand "fake-native-lib" { } "mkdir -p $out/lib && touch $out/lib/libfoo.a";

          # Library crate that declares a native dep via propagatedBuildInputs
          libCrate = mkHostCrate {
            crateName = "mylib";
            src = mkLib "src/lib.rs";
            propagatedBuildInputs = [ fakeNativeLib ];
          };

          # Binary crate with a direct dependency on libCrate
          binCrate = mkHostCrate {
            crateName = "mybin";
            src = mkFile "src/main.rs" "fn main() {}";
            dependencies = [ libCrate ];
          };

          # Intermediate library that depends on libCrate
          transitiveLib = mkHostCrate {
            crateName = "transitivelib";
            src = mkLib "src/lib.rs";
            dependencies = [ libCrate ];
          };

          # Binary crate that only depends on transitiveLib (not libCrate directly)
          transitiveBin = mkHostCrate {
            crateName = "transitivebin";
            src = mkFile "src/main.rs" "fn main() {}";
            dependencies = [ transitiveLib ];
          };
        in
        runCommand "propagated-build-inputs-test"
          {
            libCrateInputs = libCrate.completePropagatedBuildInputs;
            binCrateInputs = binCrate.completePropagatedBuildInputs;
            transitiveBinInputs = transitiveBin.completePropagatedBuildInputs;
          }
          ''
            # libCrate itself should have fakeNativeLib in completePropagatedBuildInputs
            echo "$libCrateInputs" | grep -q "${fakeNativeLib}" || {
              echo "ERROR: fakeNativeLib not in libCrate.completePropagatedBuildInputs"
              exit 1
            }

            # binCrate depends on libCrate, so fakeNativeLib should propagate
            echo "$binCrateInputs" | grep -q "${fakeNativeLib}" || {
              echo "ERROR: fakeNativeLib not propagated to binCrate.completePropagatedBuildInputs"
              exit 1
            }

            # transitiveBin → transitiveLib → libCrate: fakeNativeLib should propagate transitively
            echo "$transitiveBinInputs" | grep -q "${fakeNativeLib}" || {
              echo "ERROR: fakeNativeLib not transitively propagated to transitiveBin.completePropagatedBuildInputs"
              exit 1
            }

            touch $out
          '';

      # Test that the metadata hash (`-C metadata`, also part of the output
      # file names) does not depend on the order of the dependencies and
      # features, and differs when they or another input that changes the
      # compiled library differ: the source, the codegen flags, the build
      # inputs, the hooks and the other attributes of the derivation.
      metadataTest =
        let
          mkLibCrate =
            crateName: args:
            mkHostCrate (
              {
                inherit crateName;
                src = mkLib "src/lib.rs";
              }
              // args
            );
          depA = mkLibCrate "depa" { };
          depB = mkLibCrate "depb" { };
          depC = mkLibCrate "depc" { };
          depB2 = mkLibCrate "depb" { version = "0.2.0"; };
          mkTop =
            args:
            mkLibCrate "top" (
              {
                features = [ ];
              }
              // args
            );
          metadataOf = args: (mkTop args).metadata;
          # With crate overrides (that change the crate's attributes).
          withOverride =
            override:
            ((mkTop { }).override {
              crateOverrides = {
                top = _: override;
              };
            }).metadata;
          withArguments = arguments: ((mkTop { }).override arguments).metadata;
          procMacroWith = args: metadataOf ({ procMacro = true; } // args);
          # A crate with the same dependencies in a different order also has
          # the same metadata, so the crates that depend on it have, too.
          dependent =
            dependencies:
            (mkLibCrate "dependent" {
              dependencies = [ (mkTop { inherit dependencies; }) ];
            }).metadata;
          same = {
            dependencies = [
              (metadataOf {
                dependencies = [
                  depA
                  depB
                  depC
                ];
              })
              (metadataOf {
                dependencies = [
                  depC
                  depA
                  depB
                ];
              })
            ];
            buildDependencies = [
              (metadataOf {
                dependencies = [ depA ];
                buildDependencies = [
                  depB
                  depC
                ];
              })
              (metadataOf {
                dependencies = [ depA ];
                buildDependencies = [
                  depC
                  depB
                ];
              })
            ];
            features = [
              (metadataOf {
                features = [
                  "a"
                  "b"
                ];
              })
              (metadataOf {
                features = [
                  "b"
                  "a"
                  "b"
                ];
              })
            ];
            transitive = [
              (dependent [
                depA
                depB
              ])
              (dependent [
                depB
                depA
              ])
            ];
            # The store path of a path value, not where it is.
            pathSrc = [
              (metadataOf { src = ./.; })
              (metadataOf { src = "${./.}"; })
            ];
            # Lints don't change the compiled library.
            lints = [
              (metadataOf { })
              (metadataOf {
                lints.rust.unsafe_code = "forbid";
                capLints = "warn";
              })
            ];
            # The store path of a path value in an environment variable, not
            # where it is, and a derivation by its output path.
            envPath = [
              (metadataOf { FOO = ./.; })
              (metadataOf { FOO = "${./.}"; })
            ];
            envDerivation = [
              (metadataOf { FOO = zlib; })
              (metadataOf { FOO = "${zlib}"; })
            ];
            # The derivation gets the build inputs of the crate and of the
            # argument in one list.
            buildInputs = [
              (metadataOf { buildInputs = [ zlib ]; })
              (withArguments { buildInputs = [ zlib ]; })
            ];
            # The dependencies of a crate attribute for the platforms that
            # mkDerivation takes, e.g. those of `depsBuildBuild` for the build
            # platform, also when cross-compiling.
            crossDepsBuildBuild =
              let
                pkgs = pkgsCross.aarch64-multiplatform;
                crossMetadata =
                  depsBuildBuild:
                  (mkCrate pkgs.buildRustCrate {
                    crateName = "top";
                    src = mkLib "src/lib.rs";
                    inherit depsBuildBuild;
                  }).metadata;
              in
              [
                (crossMetadata [ pkgs.hello ])
                (crossMetadata [ "${pkgs.pkgsBuildBuild.hello}" ])
              ];
            # A crate override sets the crate's attributes.
            crateOverrides = [
              (metadataOf { patches = [ (mkFile "a.patch" "") ]; })
              (withOverride { patches = [ (mkFile "a.patch" "") ]; })
            ];
          };
          different = {
            dependencies = [
              (metadataOf {
                dependencies = [
                  depA
                  depB
                ];
              })
              (metadataOf {
                dependencies = [
                  depA
                  depB2
                ];
              })
              (metadataOf { dependencies = [ depA ]; })
            ];
            features = [
              (metadataOf { features = [ "a" ]; })
              (metadataOf {
                features = [
                  "a"
                  "b"
                ];
              })
            ];
            transitive = [
              (dependent [ depA ])
              (dependent [ depB ])
            ];
            src = [
              (metadataOf { })
              (metadataOf { src = mkFile "src/lib.rs" "pub fn test() -> i32 { return 42; }"; })
              (metadataOf { src = ./.; })
            ];
            patches = [
              (metadataOf { })
              (metadataOf { patches = [ (mkFile "a.patch" "") ]; })
              (metadataOf { patches = [ (mkFile "b.patch" "") ]; })
            ];
            # The crate's attributes `extraRustcOpts` and `codegenUnits`.
            extraRustcOpts = [
              (metadataOf { })
              (metadataOf { extraRustcOpts = [ "-C debug-assertions" ]; })
            ];
            extraRustcOptsForBuildRs = [
              (metadataOf { })
              (metadataOf { extraRustcOptsForBuildRs = [ "-C debug-assertions" ]; })
            ];
            release = [
              (metadataOf { })
              (metadataOf { release = false; })
            ];
            codegenUnits = [
              (metadataOf { })
              (metadataOf { codegenUnits = 16; })
            ];
            # The flags from the argument (e.g. `.override`), too.
            overrideExtraRustcOpts = [
              (metadataOf { })
              ((mkTop { }).override { extraRustcOpts = [ "-C debug-assertions" ]; }).metadata
            ];
            defaultCodegenUnits = [
              (metadataOf { })
              ((mkCrate (buildRustCrate.override { defaultCodegenUnits = 16; }) {
                crateName = "top";
                src = mkLib "src/lib.rs";
                features = [ ];
              }).metadata
              )
            ];
            crateOverridesPatches = [
              (metadataOf { })
              (withOverride { patches = [ (mkFile "a.patch" "") ]; })
              (withOverride { patches = [ (mkFile "b.patch" "") ]; })
            ];
            crateOverridesExtraRustcOpts = [
              (metadataOf { })
              (withOverride { extraRustcOpts = [ "-C debug-assertions" ]; })
            ];
            procMacroExtraRustcOpts = [
              (procMacroWith { })
              (procMacroWith { extraRustcOptsForProcMacro = [ "-C debug-assertions" ]; })
              (procMacroWith { extraRustcOpts = [ "-C overflow-checks" ]; })
              ((mkTop { procMacro = true; }).override {
                extraRustcOptsForProcMacro = [ "-C target-cpu=native" ];
              }).metadata
            ];
            # `src = null` evaluates.
            nullSrc = [
              (metadataOf { })
              (metadataOf { src = null; })
            ];
            build = [
              (metadataOf { })
              (metadataOf { build = "build.rs"; })
            ];
            # In CARGO_PKG_AUTHORS.
            authors = [
              (metadataOf { })
              (metadataOf { authors = [ "Other <other@example.com>" ]; })
            ];
            # The hooks of the crate, and those of the argument.
            hooks = [
              (metadataOf { })
            ]
            ++
              lib.concatMap
                (hook: [
                  (metadataOf { ${hook} = "true"; })
                  (withArguments { ${hook} = "echo ${hook}"; })
                ])
                [
                  "preUnpack"
                  "postUnpack"
                  "prePatch"
                  "postPatch"
                  "preConfigure"
                  "postConfigure"
                  "preBuild"
                  "postBuild"
                  "preInstall"
                  "postInstall"
                ];
            inputs = [
              (metadataOf { })
              (metadataOf { buildInputs = [ zlib ]; })
              (metadataOf { nativeBuildInputs = [ zlib ]; })
              (metadataOf { propagatedBuildInputs = [ (mkFile "p" "") ]; })
              (metadataOf { buildInputs = [ (mkFile "a" "") ]; })
              # Nulls and nested lists, as mkDerivation takes them.
              (metadataOf {
                buildInputs = [
                  null
                  [ (mkFile "b" "") ]
                ];
              })
              (withArguments { nativeBuildInputs = [ (mkFile "c" "") ]; })
              (metadataOf { depsBuildBuild = [ (mkFile "d" "") ]; })
              (metadataOf { depsHostHost = [ (mkFile "d" "") ]; })
              (metadataOf { propagatedNativeBuildInputs = [ (mkFile "d" "") ]; })
            ];
            env = [
              (metadataOf { })
              (metadataOf { FOO = "1"; })
              (metadataOf { FOO = "2"; })
              (metadataOf { BAR = "1"; })
              (metadataOf { env.FOO = "1"; })
              (metadataOf { FOO = ./.; })
              (metadataOf { FOO = zlib; })
              (metadataOf {
                FOO = [
                  "1"
                  "2"
                ];
              })
              (metadataOf {
                FOO = [
                  "2"
                  "1"
                ];
              })
              (metadataOf { FOO = 3; })
              (metadataOf { FOO = false; })
            ];
          };
          check =
            kind: expectSame: name: values:
            let
              unique = lib.unique values;
              ok = if expectSame then lib.length unique == 1 else unique == values;
            in
            lib.optionalString (!ok) ''
              echo "ERROR: ${kind}.${name}: metadata ${toString values}"
              failed=1
            '';
        in
        runCommand "metadata-test" { } ''
          failed=
          ${lib.concatStrings (lib.mapAttrsToList (check "same" true) same)}
          ${lib.concatStrings (lib.mapAttrsToList (check "different" false) different)}
          [ -z "$failed" ] && touch $out
        '';
    }
  );
  test = releaseTools.aggregate {
    name = "buildRustCrate-tests";
    meta = {
      description = "Test cases for buildRustCrate";
      maintainers = [ ];
    };
    constituents = builtins.attrValues (lib.filterAttrs (_: v: lib.isDerivation v) tests);
  };
}
