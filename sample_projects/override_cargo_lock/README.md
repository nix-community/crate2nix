# override_cargo_lock

A crate without a checked-in `Cargo.lock`, like most libraries.

`tests.nix` generates its `Cargo.nix` with `tools.generatedCargoNix` and the
`cargoLock` argument, once for each lock file in `locks/`, which pin
different versions of `nix-base32`.
