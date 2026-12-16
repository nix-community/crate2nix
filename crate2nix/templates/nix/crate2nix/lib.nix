# crate2nix's Nix library for a generated Cargo.nix that doesn't embed it
# (`"embedLib": false` in crate2nix-generate.json, or `crate2nix generate
# --no-embed-lib`). Such a Cargo.nix takes it as `crate2nixLib.cargoNixLib`,
# e.g. `crate2nixLib = crate2nix.lib;` (crate2nix's flake).
#
# A Cargo.nix that embeds the library includes these files instead.
rec {
  # The interface between a generated Cargo.nix and this library: the
  # arguments of `cargoNix` and the data that Cargo.nix passes to it.
  # Increase it when either side changes in a way the other can't handle: a
  # Cargo.nix generated before can't use this library, or one generated
  # after passes arguments or data that a library of this version would
  # refuse or ignore.
  interfaceVersion = 2;

  # `{ lib }: { ... }`: the `crate2nixConfig` library.
  crate2nixConfigLib = import ./config.nix;

  # `{ lib }: { ... }`: reads `.cargo/config.toml`.
  dotCargoConfigLib = import ./cargo-config.nix;

  # The functions of `internal` of a Cargo.nix, for its data (`crates`,
  # ...) and settings.
  cargoNixInternal = import ./default.nix;

  # crate2nix's variant of nixpkgs' `buildRustCrate`, which base configs use.
  # An embedded library doesn't have it.
  buildRustCrateForPkgs =
    if builtins.pathExists ../../../../nix/build-rust-crate then
      (import ../../../../nix/build-rust-crate { }).buildRustCrateForPkgs
    else
      throw ''
        crate2nix: this copy of crate2nix's Nix library lacks crate2nix's buildRustCrate, which the base config uses. Use the library in a copy of the whole repository, or set
          buildRustCrateForPkgs = pkgs: pkgs.buildRustCrate;
        in crate2nix-config.nix.'';

  # The attributes of a Cargo.nix, from its arguments and data: what a
  # generated Cargo.nix evaluates to.
  cargoNix = import ./cargo-nix.nix {
    inherit crate2nixConfigLib dotCargoConfigLib cargoNixInternal;
    crate2nixBuildRustCrateForPkgs = buildRustCrateForPkgs;
  };
}
