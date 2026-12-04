# The directories as `Cargo.nix` lists them for a workspace in `inner`.
# The list deliberately reaches above the store path of a store copy of
# `outer` or `inner`: those directories must not be read.
[
  ./.
  ../.
  ../..
  ../../..
]
