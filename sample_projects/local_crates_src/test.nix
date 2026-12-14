# Builds the workspace with the `localCratesSrc` and `localCratesFileset`
# options of crate2nixConfig.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix ? ./Cargo.nix
}:
let
  inherit (pkgs) lib;

  # The workspace, but the greeting crate says that it was built from the
  # alternative source.
  alternativeSrc = pkgs.runCommand "local_crates_src-alternative" { } ''
    cp -r ${./.} $out
    chmod -R u+w $out
    substituteInPlace $out/crates/greeting/src/lib.rs \
      --replace-fail '"original"' '"alternative"'
  '';

  original = pkgs.callPackage generatedCargoNix { };

  # A source in the store (a string, not a path) only works with the default
  # filter.
  alternative = pkgs.callPackage generatedCargoNix {
    crate2nixConfig.localCratesSrc = path:
      assert lib.assertMsg (builtins.elem path [ "" "/crates/greeting" ])
        "unexpected localCratesSrc argument: ${path}";
      alternativeSrc + path;
  };

  withoutMarkdown = pkgs.callPackage generatedCargoNix {
    crate2nixConfig.localCratesFileset = { src, crateName, version, features, relativePath, packageId, ... }@crate:
      assert lib.assertMsg
        (crateName != "greeting" || (relativePath == "/crates/greeting" && features == [ "shout" ]))
        "unexpected localCratesFileset argument for ${packageId} ${version}: ${builtins.toJSON features}";
      lib.fileset.difference
        (original.defaultLocalCratesFileset crate)
        (lib.fileset.fileFilter (file: file.hasExt "md") src);
  };

  greeting = cargoNix:
    lib.findFirst (d: d.crateName == "greeting") (throw "no greeting dependency")
      cargoNix.workspaceMembers.local_crates_src.build.dependencies;
in
pkgs.runCommand "local_crates_src"
{
  crateName = "local_crates_src";
} ''
  echo "The default source filter keeps NOTES.md."
  test -e ${(greeting original).src}/NOTES.md
  echo "localCratesFileset removes it."
  test ! -e ${(greeting withoutMarkdown).src}/NOTES.md
  test -e ${(greeting withoutMarkdown).src}/src/lib.rs

  ${original.workspaceMembers.local_crates_src.build}/bin/local_crates_src \
    | grep 'Hello from the original source, shouting!'
  ${withoutMarkdown.workspaceMembers.local_crates_src.build}/bin/local_crates_src \
    | grep 'Hello from the original source, shouting!'

  mkdir -p $out/bin
  ln -s ${alternative.workspaceMembers.local_crates_src.build}/bin/local_crates_src $out/bin/local_crates_src
''
