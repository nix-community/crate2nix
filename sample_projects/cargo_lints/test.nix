# `lints = "cargo"` applies the `[lints]` of Cargo.toml that cargo passes to
# rustc; without it (crate2nix 0.15's default), they are ignored.
{ pkgs ? import ../../nix/nixpkgs.nix { config = { }; }
, lib ? pkgs.lib
, generatedCargoNix
}:
let
  withLints = pkgs.callPackage generatedCargoNix {
    crate2nixConfig.localCrates.lints = "cargo";
  };
  withoutLints = pkgs.callPackage generatedCargoNix { };
  withBaseConfig = pkgs.callPackage generatedCargoNix {
    crate2nixConfig.baseConfig = "0.16";
  };
  # The lints of the crates, as Cargo.nix carries them.
  cargoLints = withoutLints.internal.crates.cargo_lints.cargoLints;
  memberCargoLints = withoutLints.internal.crates.cargo_lints_member.cargoLints;
  # buildRustCrate passes the lints to rustc in the build phase.
  hasFlags = cargoNix: crate: flags:
    lib.hasInfix " ${flags} " cargoNix.workspaceMembers.${crate}.build.buildPhase;
in
# `lints.workspace = true` resolved, the rustdoc lints kept in Cargo.nix.
assert cargoLints.rust.unsafe_code == "forbid";
assert cargoLints.clippy.all == { level = "warn"; priority = -1; };
assert cargoLints.rustdoc.broken_intra_doc_links == "deny";
assert memberCargoLints == { rust.dead_code = "allow"; };
# Applied: rust and clippy, the lower priority first, not rustdoc.
assert hasFlags withLints "cargo_lints" "-W clippy::all -F unsafe_code";
assert !hasFlags withLints "cargo_lints" "-D rustdoc::broken_intra_doc_links";
assert hasFlags withLints "cargo_lints_member" "-A dead_code";
# Not applied without `lints`.
assert !hasFlags withoutLints "cargo_lints" "-F unsafe_code";
assert !hasFlags withoutLints "cargo_lints_member" "-A dead_code";
# The base config applies them, capped at "warn".
assert hasFlags withBaseConfig "cargo_lints" "-W clippy::all -F unsafe_code";
assert withBaseConfig.workspaceMembers.cargo_lints.build.capLints == "warn";
withLints.workspaceMembers.cargo_lints.build
