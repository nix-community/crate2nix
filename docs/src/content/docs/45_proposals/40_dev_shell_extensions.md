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
* **Conflicts**: an option of the whole build, e.g. `devInputsEnv`, for the variables of
  the shell, instead of `allCrates.devInputs.env`. No `devInputs.enable` would affect it.
