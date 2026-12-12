# Handoff: crate2nixConfig follow-up work

From the cloud session that built `crate2nixConfig` (account of the
maintainer, session_0133xrimJ93VAmG5jWdepV3U), to the agent on breezy in
the `check-follow-ups` worktree. Status of 2026-12-12 ~12:10 UTC.

## Standing instructions from the user

* Break the work into multiple PRs. Get each one peer-reviewed (we used the
  `code-review` skill with `--comment`), fix or answer every finding with a
  reply on its thread, wait for CI (`tests (ubuntu-latest)`, which runs
  `nix flake check`) to be green, then **merge** (merge commit, not squash).
  The user explicitly asked for this cycle: "get it peer-reviewed and
  merged".
* Follow CLAUDE.md: `nixfmt` for `crate2nix/templates/nix/crate2nix/*.nix`
  and the `.tera` output, `nixpkgs-fmt` elsewhere; regenerate the checked-in
  `Cargo.nix` files (`./regenerate_cargo_nix.sh`); the generated `Cargo.nix`
  must stay `nixfmt`-stable; markdownlint must pass on docs
  (`nix flake check` runs it via pre-commit).
* Keep existing tests of old syntax for backwards compatibility; add
  new-syntax twins next to them.
* Don't introduce interim APIs that would change before the release.
* Every PR updates the design page's "Implementation status"
  (`docs/src/content/docs/30_building/36_crate2nix_config.md`) and adds a
  CHANGELOG entry (Unreleased → New features) with the PR number.

## Done (merged to master)

| PR   | What                                                                 |
| :--- | :------------------------------------------------------------------- |
| #588 | core: layers, per-crate merging, validation, inspection              |
| #589 | the arguments of `Cargo.nix` as options                              |
| #590 | JSON mode (`lib/build-from-json.nix`)                                |
| #591 | base configs `"0.16"`, `"0.16-workspace"`                            |
| #592 | `--base-config`, library shipped with crate2nix (`crate2nixLib`)      |
| #593 | flake-parts module `crate2nix.flakeModules.default`                   |

## In flight: PR #596 — crateConfig deprecation

Branch `crate2nix-config/crate-config-deprecation`. `crateConfig` and
`crate-config.nix` keep working unchanged and warn once; migration table on
`35_crate_config.md`. Reviewed (5 nits, all fixed or answered, replies
posted). **Next step: wait for CI on the head, then merge.** I unsubscribed
this session from it.

## Decided by the user, to implement

1. **crateConfig**: keep + warn, remove after 0.16 → PR #596 (above).
2. **`lints = "cargo"`**, as recommended:
   * The generator reads `[lints]` of local crates from their `Cargo.toml`
     (`cargo metadata` doesn't report it), resolving
     `lints.workspace = true` from the workspace root, and writes it into
     `Cargo.nix` per crate (and into the JSON output).
   * New layer option `lints`: `null` (default, ignored as in 0.15),
     `"cargo"` (use the generated table), or a table of your own; passed to
     `buildRustCrate`'s `lints` argument (crate2nix's vendored
     `buildRustCrate` already has `lintsToRustcFlags`; check what nixpkgs'
     `buildRustCrate` does with it).
   * Base config `"0.16"` (in `baseConfigs` in
     `crate2nix/templates/nix/crate2nix/config.nix`) sets
     `localCrates.lints = base "cargo"` (the comment there marks the spot).
     Must land before the 0.16 release: base configs freeze at release.
3. **Checks in 0.16: `tests`, `doc` and `clippy`** (user: "doc and clippy
   should be part of 0.16"); `fmt` after 0.16. Planned PRs:
   * 3a: checks machinery, the `tests` check (all test targets, default
     runner, one derivation per member), `workspaceMembers.<m>.checks.<c>`,
     flat `cargoNix.checks` (`"<member>-<check>"`), flake-parts module
     `checks.enable` (off by default, like `packages.enable`), and
     `"0.16"` enabling `localCrates.checks.tests`. Tests run in
     `checkPhase` with `runHook preCheck/postCheck`.
   * 3b: `doc` (doctests).
   * 3c: `clippy`, a second compilation with `clippy-driver` (never blocks
     the deployed build); `checks.clippy.args`; supersedes PR #445.
   * `doc`/`clippy` need crate2nix's own `buildRustCrate`; with nixpkgs'
     one, enabling them is an evaluation error that says how to switch.
   * Design: "Checks in a flake" on the design page and
     `docs/src/content/docs/30_building/50_checks.md` (approved).
4. **`test.run`**: run options before 0.16 (no runners): `enable`,
   `inputs`, `env`, `flags`, `preRun`/`postRun` at `test.run."*"`,
   `test.run.<kind>."*"`, `test.run.<kind>.<target>`, merged like build
   options, applied in the one `tests` derivation. Runners after 0.16.
5. **Not a decision, planned before 0.16**: config lists that survive
   crate overrides. Pass `buildInputs`, `nativeBuildInputs`,
   `extraRustcOpts`, `extraRustcOptsForBuildRs` as `buildRustCrate`
   arguments (appended after crate overrides, like `addNativeBuildInputs`
   in `default.nix`), so nixpkgs' `openssl-sys` override doesn't drop
   them. Documented as a known limitation today (design page, "Order").

## Still open — ask the user before implementing

My recommendations, sent to the user; no answer yet:

* **Kind level in `checks`?** The user asked whether `checks` should get a
  kind level like `test.run.<kind>.<target>`. Recommendation: no. Kinds stay
  in `test.run` (`test.run.<kind>."*".enable` chooses which test kinds the
  `tests` check runs); clippy gets a `targets` option
  (`checks.clippy.targets = [ "lib" "bins" ]`, like `--lib/--bins/--tests`).
  A second path such as `checks.tests.integration.enable` would duplicate
  `test.run` and could disagree.
* **`rustcWrapper` public?** It's the hook for checks that recompile the
  crate with another driver in place of `rustc` (clippy-driver; also dylint,
  sanitizers, analysers), reusing build script output and dependencies.
  Public would freeze how `buildRustCrate` invokes the compiler (args, env,
  outputs, interplay with `extraRustcOpts`/`lints`/`capLints`, crate2nix's
  `buildRustCrate` only). Recommendation: internal for 0.16, used by
  clippy only.
* **nextest**: user prefers integration points over built-in support;
  after 0.16 is fine. Built in would make crate2nix track nextest's
  metadata formats, version pinning, its config/profiles/retries/JUnit, and
  its bugs. On top it needs: (1) the test build with `tests.json` — add a
  version field and document it as a stable interface for 0.16; (2) a
  **crate-level** `runner` at `test.run."*"` receiving the whole test build
  (nextest schedules all binaries itself, so the per-target runner isn't
  enough); (3) `env`/`flags`/`inputs` passed to the runner. Recommendation:
  crate-level runner as the integration point, after 0.16, nextest as an
  example or small separate flake. (A custom check with `script` and
  `testBinaries` works as a stopgap.)

## Things to know about the code

* Library: `crate2nix/templates/nix/crate2nix/config.nix` (options, base
  configs, `resolve`, `interfaceVersion = 1` — bump with incompatible
  changes, together with the check in `Cargo.nix.tera`).
* Integration: `crate2nix/templates/nix/crate2nix/default.nix`
  (`applyCrate2nixConfig`, `crate2nixConfigResolved`), the template
  `crate2nix/templates/Cargo.nix.tera`, JSON mode `lib/build-from-json.nix`.
* Unit tests: `crate2nix/templates/nix/crate2nix/tests/crate2nixConfig.nix`
  (run via `./nix-test.sh ./crate2nix/templates/nix/crate2nix/tests/default.nix`).
* Sample tests: `sample_projects/crate2nix_config/` and the
  `*crate2nix-config.nix` twins; entries and checks in `tests.nix`.
* Lessons from review rounds: name module `_file`s so errors don't say
  `<unknown-file>`; warnings belong in a shared thunk (not inside per-crate
  lambdas); `appliedCargoNix` drops null arguments except
  `crate2nixConfigFile` (documented); don't assume pure evaluation can't
  read store paths (CI's Nix can).
