# Creating a release

Release checklist for crate2nix maintainers.

- [ ] Update flake dependencies: `nix flake update`
- [ ] Also in the template, except crate2nix, which is locked to the release
      afterwards: `nix flake update --flake ./templates/flake-binary nixpkgs
      flake-parts rust-overlay`, then `nix flake check` in a copy of it
- [ ] `./run_tests.sh`
- [ ] Verify build on Mac OS X
- [ ] Verify that generated output looks nice
- [ ] Verify that CHANGELOG is up-to-date
- [ ] Verify that new features are documented
- [ ] In the CHANGELOG, rename "Unreleased" to the version and date
- [ ] Bump version in `crate2nix/Cargo.toml` to the release, e.g. from
      `0.16.0-alpha.1` to `0.16.0`
- [ ] `./run_tests.sh` to regenerate sources after version bump
- [ ] Tag version e.g. `0.14.2` (without leading `v`)
- [ ] Push
- [ ] `cargo publish`
- [ ] Create release from tag

Directly afterwards, before anything else is merged to master:

- [ ] In `docs/releases.nix`: add the release, so that its docs stay published
      (`nix flake prefetch github:nix-community/crate2nix/<tag>` prints the
      hash). Remove the oldest one if there are more than a few
- [ ] Bump version in `crate2nix/Cargo.toml` to the first alpha version of the
      next minor version, e.g. `0.17.0-alpha.1`
- [ ] In `flake.nix`: bump input `crate2nix_stable` to the new tag
- [ ] Lock the template's crate2nix to the same commit, so that `nix flake init`
      gives the release:
      `nix flake lock --flake ./templates/flake-binary --override-input crate2nix
      github:nix-community/crate2nix/<commit of the tag>`. The check
      `flake-template-locks-release` fails until both are bumped
- [ ] Add an empty "Unreleased" section to the CHANGELOG
- [ ] `./run_tests.sh` to regenerate sources after version bump. It fails if
      `docs/releases.nix` and the version don't fit together (but it doesn't
      notice a missing release after a bump to `X.0`)

So master always has an alpha version, except for the release commit itself.
The docs of master are published under its minor version, e.g. `/0.17/`, with a
note that it is unreleased.

For a patch release of an older minor version (e.g. `0.16.1` from a branch),
master keeps its version: only change the `rev` and `hash` of that minor version
in `docs/releases.nix`, and `crate2nix_stable` and the template's lock if it is
the latest release.
If there is a docs branch for it, e.g. `docs/0.16`, merge the new tag into that and
use its head as `rev`.
