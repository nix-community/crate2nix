# Kani with separate build and target compilers

This opt-in example exercises `allCrates.targetPlatform` with the upstream
[Kani Rust Verifier](https://github.com/model-checking/kani). Run from the repository root:

```sh
nix-build --extra-experimental-features flakes sample_projects/kani_target_platform
cat result
```

The example pins Kani 0.67.0 and its matching nightly Rust toolchain, and
currently supports x86_64 Linux. It is not part of the regular Nix test suite
and adds no toolchain downloads or evaluation to ordinary crate2nix builds.

`shared` is compiled twice: with Kani's compiler for the target library and
with ordinary Rust for the build script and proc-macro. The Kani harness
checks those roles while verifying a property over every `u8` input. The
Nix expression also compares derivation paths to check that the proc-macro
is reused between ordinary and Kani builds.

The harness uses Kani's standalone driver to link the library graph built by
crate2nix. This is an example of compiler integration, not a general
replacement for `cargo kani` or support for all of its options. When using a
new Kani release, update the bundled compiler, nightly and flags together.
