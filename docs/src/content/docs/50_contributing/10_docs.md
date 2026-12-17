---
title: Documentation
description: How to contribute to the documentation.
---

* You learned something about `crate2nix` that isn't documented or described in a
bad way?
* You noticed some bad grammar?
* You spotted some overcomplicated wording?
* You want to spice up the layout?

🚀 Awesome. Contribute by improving the documentation! If you are not sure about
something, make a rough draft or explain what you want to do, submit a PR and ask
for feedback early. Our [contribution policy](/crate2nix/50_contributing/00_intro/)
applies to documentation, too.

## ⚡ Editing directly in GitHub

:::note
Only recommended for small changes.
:::

If you want to edit an already existing page, you can click on
the "Edit page" link at the bottom of the page. It will lead you to in-place
editing in GitHub.

This will eventually allow you to create a pull request with your changes.
Check for any "build errors" — there is some linting that is run across
the markdown files and it is rather strict.

## 💻 Editing the documentation in a local copy

`crate2nix` uses Starlight and Astro to provide this GitHub page. All the docs
are in the docs folder of the source repo.

### 🥇 Recommended workflow

* **Enter a dev shell**: `nix develop` or `direnv allow` if you use [direnv](https://direnv.net/).
* **Enter docs directory**: `cd docs`
* **Install dependencies**: `npm install`
* **Preview your docs continuously**: `npm run dev`
* **Edit Loop**
  * **Edit**: Make your changes.
  * **Preview**: Preview your changes [locally](http://localhost:4321/crate2nix/).
  * **Build in nix**: `git add` your changes.
  * **Lint**: `pre-commit` run local lints.
* **CHANGELOG**: Add yourself to the changelog to get some well-deserved
  recognition in the release notes!
* **Build in nix**: run `nix flake check`.
* **Create your pull request**

### 🧞 Using NPM Commands

All commands are run from the docs folder of the project, from a terminal:

| Command                   | Action                                                                 |
| :------------------------ | :--------------------------------------------------------------------- |
| `nix develop`             | Enter a dev shell if you haven't enabled [direnv](https://direnv.net/) |
| `npm install`             | Installs dependencies                                                  |
| `npm run dev`             | Starts local dev server at `localhost:4321`                     `      |
| `npm run build`           | Build your production site to `./dist/`                                |
| `npm run preview`         | Preview your build locally, before deploying                           |
| `npm run astro ...`       | Run CLI commands like `astro add`, `astro check`                       |
| `npm run astro -- --help` | Get help using the Astro CLI                                           |

### 🧞 Linting, checking, building

| Command            | Action                                                                 |
| :----------------- | :--------------------------------------------------------------------- |
| `nix develop`      | Enter a dev shell if you haven't enabled [direnv](https://direnv.net/) |
| `nix build .#docs` | Building docs with nix                                                 |
| `nix flake check`  | Running build AND lints                                                |
| `pre-commit`       | Running pre-commit lints without committing.                           |

### 🛠️ The option reference

The [option reference](/crate2nix/90_reference/30_options/) is generated from the
option definitions in `crate2nix/templates/nix/crate2nix/config.nix` (`crate2nixConfig`)
and `nix/flake-module.nix` (the flake-parts module) by `docs/options.nix`. To change
it, change the `description` of the option (Markdown, like in NixOS modules) and run
`docs/regenerate_options.sh`. The page is checked in, so that
the docs of a release show the options of that release; the check
`docs-options-up-to-date` of `nix flake check` fails if it is out of date.

## 🏷️ Versions

The docs are published per minor version, e.g. at `/crate2nix/0.15/`:

* The docs on master belong to the next release, the version in
  `crate2nix/Cargo.toml`.
* `docs/releases.nix` lists the published releases. Their content comes from
  the release, the layout from master.
* To fix the docs of a release, commit the fix to its docs branch, e.g.
  `docs/0.15`, which starts at the release's tag and only changes docs. Then
  change `rev` and `hash` in `docs/releases.nix` on master. Fix the docs on master,
  too, if they have the same problem.

Write links to other pages without a version, e.g. `/crate2nix/50_contributing/05_code/`.
`nix build .#docs` adds it, and fails for links to pages or anchors that don't exist. URLs
without a version redirect to the latest release, or to the newest version that has the page.

## 🗂️ Where a page goes

Each directory of `src/content/docs` is a section of the sidebar, listed in
`astro.config.mjs`. The number prefixes of directories and files order them, and are
part of the URLs:

| Section             | Directory             | For                                                                             |
| :------------------ | :-------------------- | :------------------------------------------------------------------------------ |
| Getting Started     | `10_getting_started`  | setting up a project, starting with the recommended setup                       |
| Generating          | `20_generating`       | how to get a `Cargo.nix`                                                        |
| Building            | `30_building`         | building the crates, the overview of `crate2nixConfig`, flakes, buildRustCrate  |
| Configuring Crates  | `32_configuring`      | what gets compiled, one topic per page: features, native dependencies, profiles |
| Toolchains          | `35_toolchains`       | other Rust toolchains                                                           |
| Testing & Checks    | `37_testing`          | checks, tests, test binaries                                                    |
| External Sources    | `40_external_sources` | crates that aren't in the repository                                            |
| Proposals           | `45_proposals`        | approved designs that aren't implemented yet; they move when they are           |
| Contributing        | `50_contributing`     | working on crate2nix                                                            |
| Design & Background | `70_design`           | why crate2nix works the way it does                                             |
| Reference           | `90_reference`        | complete lists: options, semantics, restrictions, the changelog                 |

A how-to page shows how to do one thing and links to the reference for the details,
rather than repeating them. Moving or renaming a page changes its URL: update the links,
also those in the code (`nix build .#docs` finds them), and add the old URL to
`docs/moved-pages.json`, so that it redirects to the new one. Generated `Cargo.nix`
files, the 0.15 docs and other sites link to the old URLs.

## 🚀 Docs Project Structure

Inside of your Astro + Starlight project, you'll see the following folders and files:

```text
.
├── public/
├── src/
│   ├── assets/
│   ├── content/
│   │   └── docs/
│   └── content.config.ts
├── astro.config.mjs
├── package.json
└── tsconfig.json
```

Starlight looks for `.md` or `.mdx` files in the `src/content/docs/` directory.
Each file is exposed as a route based on its file name.

Images can be added to `src/assets/` and embedded in Markdown with a relative link.

Static assets, like favicons, can be placed in the `public/` directory.

## 👀 Want to learn more about Starlight/Astro?

Check out [Starlight’s docs](https://starlight.astro.build/),
read [the Astro documentation](https://docs.astro.build),
or jump into the [Astro Discord server](https://astro.build/chat).

## 👀 Want to learn more about structuring documentation?

And help me with it 😀

* Read [about the Diátaxis framework](https://diataxis.fr/).
