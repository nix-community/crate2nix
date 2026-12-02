# A crate-config.nix with a plain attribute set instead of a function.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, generatedCargoNix
}:
let
  withAttrsetConfig = pkgs.runCommand "crate_config_attrset" { } ''
    cp -r ${generatedCargoNix} $out
    chmod -R u+w $out
    echo '{ extraRustcOpts = [ "--cfg" "crate_config_all" ]; }' > $out/crate/crate-config.nix
  '';
in
(pkgs.callPackage withAttrsetConfig { }).rootCrate.build
