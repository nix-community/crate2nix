---
title: Contribution policy
description: About contributing to crate2nix, and our contribution policy.
---

This page is our contribution policy. In short:

* [Talk to us first](#-what-we-are-looking-for) before working on larger
  features.
* Using AI tools is fine, if you [disclose it, own the change and verify
  it](#-aillm-assisted-contributions).
* Add [tests](/crate2nix/50_contributing/05_code/#running-tests) and a
  [CHANGELOG entry](#-changelog).
* You license your changes under all current
  [licenses](https://github.com/nix-community/crate2nix#license) of the project.

## 🧭 What we are looking for

Contributions in the form of documentation and bug fixes are highly welcome.
Please start a discussion with us maintainers before working on larger features.

Feature ideas are also welcome — just know that this is a pure hobby side
project and we might not allocate a lot of bandwidth to this. Therefore, important
bug fixes are always prioritized.

:::tip[⚖️ Important Legal Notice]
By submitting a pull request, you agree to license your changes via all the
current licenses of the project.

:::

## 🤖 AI/LLM-assisted contributions

Using AI tools is fine. We ask for openness and ownership:

* **Disclose it.** Say in the pull request description whether and how you
  used AI tools, e.g. "Claude Code wrote the first draft, I revised the
  feature resolution part by hand."
* **Own it.** You are the author. You should understand every line you
  submit and be able to explain and defend it in review.
* **Verify it.** Describe what you did to check the change: which tests
  you ran or added, which projects you tried it on, what you looked at
  manually.

We do not want pull requests that the author has not read or tested
themselves. Reviewing them costs us more time than writing the code. If you
have an idea but not the time to see it through, that's welcome too: open a
[feature request](https://github.com/nix-community/crate2nix/issues) or a
pull request with a short proposal document instead of code.

## 🥳 CHANGELOG

Add your change to the CHANGELOG.

* **New Features**: Let people know about new features.
* **Breaking Changes**: Let people know about breaking changes. Of course, please
  keep them rare and if at all possible warn people for a few releases before
  implementing them.
* **Recognition**: That way you ensure that your contribution is recognized in the
  next release notes 🤗.
