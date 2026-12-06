# The directories as `Cargo.nix` lists them for a workspace in `no-config`,
# which has no `.cargo/config.toml` of its own: only its parent `outer` has
# one.
[
  ./.
  ../.
]
