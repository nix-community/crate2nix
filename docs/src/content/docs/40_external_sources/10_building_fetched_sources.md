---
title: Building fetched sources
---

* ✅ No need to install `crate2nix`.
* ✅ Auto-generates nix from your `Cargo.lock` file.
* ⚠️ Uses the [import from derivation](https://nixos.org/manual/nix/stable/language/import-from-derivation)
  feature from Nix which may lead to disabling build parallelism.

Do you want to build a rust binary but you cannot simply add the necessary nix-files
to the source repository? You don't need to.

The `crate2nix` repo itself contains an example: it builds
[nix-test-runner](https://github.com/stoeffel/nix-test-runner), an external
repository without nix files, using the
[tools.nix](/crate2nix/20_generating/20_auto_generating/) support.

The sources are flake inputs that are not flakes themselves, so that their own
inputs do not end up in the dependency graph:

```nix
# flake.nix
{
  # ...
  inputs = {
    # ...

    nix-test-runner = {
      url = "github:stoeffel/nix-test-runner";
      flake = false;
    };

    # The last stable crate2nix release and the latest stable NixOS release
    # build the test runner, so that it works even if the current branch has
    # broken stuff.
    crate2nix_stable = {
      url = "github:nix-community/crate2nix/0.15.0"; # the repo pins its commit
      flake = false;
    };
    nixpkgs_stable = {
      url = "github:NixOS/nixpkgs/nixos-26.11";
      flake = false;
    };
  };

  # ...
}
```

`nix/flakeInput.nix` reads the locked inputs from `flake.lock`, so that they
can be fetched with `builtins.fetchTree` from non-flake Nix code, too:

```nix
# nix/nix-test-runner/default.nix (abridged)
let
  flakeInput = import ../flakeInput.nix;
in
{ system ? builtins.currentSystem
, crate2nix_stable ? builtins.fetchTree (flakeInput "crate2nix_stable")
, nixpkgs_stable ? builtins.fetchTree (flakeInput "nixpkgs_stable")
, nixTestRunnerSrc ? builtins.fetchTree (flakeInput "nix-test-runner")
, pkgs ? import nixpkgs_stable { inherit system; }
, crate2nixTools ? pkgs.callPackage "${crate2nix_stable}/tools.nix" { }
}:
{
  package = pkgs.callPackage ./package.nix {
    inherit crate2nixTools;
    src = nixTestRunnerSrc;
  };
  # ...
}
```

```nix
# nix/nix-test-runner/package.nix (abridged)
{ pkgs
, crate2nixTools
, src # defaults to the nix-test-runner input
}:
let
  nixTestRunner = crate2nixTools.appliedCargoNix {
    name = "nix-test-runner";
    inherit src;
  };
in
nixTestRunner.rootCrate.build
```

In a flake, pass the inputs instead, as `crate2nix/flake-module.nix` does in
flake-parts' `perSystem` (where `system` and `inputs` are in scope):

```nix
import ./nix/nix-test-runner {
  inherit system;
  inherit (inputs) crate2nix_stable nixpkgs_stable;
  nixTestRunnerSrc = inputs.nix-test-runner;
}
```
