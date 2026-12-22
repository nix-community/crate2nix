---
title: Dev shell extensions
sidebar:
  badge: { text: 'Proposal', variant: 'caution' }
---

:::caution[Proposal]
Not implemented yet. [`devInputs`](/crate2nix/30_building/60_dev_shell/) is, for
[#111](https://github.com/nix-community/crate2nix/issues/111). These are the questions that
its proposal left open. As options, all of them can be added without changing existing
shells.
:::

* **What the tests need to run**: `devInputs` leaves it out, see [What tests need to
  run](/crate2nix/30_building/60_dev_shell/#what-tests-need-to-run). An option could add `inputs` and `env` of the members'
  `test.run."*"`, where they are useful in a shell. The variables may differ per test
  target.
* **Cross-compilation**: setting `CARGO_TARGET_<TRIPLE>_LINKER` and `CC_<target>`.
* **flake-parts**: an option `crate2nix.addToDevshells` of the
  [flake-parts module](/crate2nix/30_building/30_flakes/#with-flake-parts), a list of the
  shells of [devshell's flake-parts module](https://flake.parts/options/devshell.html)
  (`devshells.<name>`) that get the `devInputs` of the workspace, merged with your
  packages. devshell doesn't run setup hooks, so it also has to set the variables that
  these set, e.g. `PKG_CONFIG_PATH`.
* **Conflicts**: an option of the whole build, e.g. `devInputsEnv`, for the variables of
  the shell, instead of `allCrates.devInputs.env`. No `devInputs.enable` would affect it.
