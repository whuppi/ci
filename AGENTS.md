<!-- Generated file — do not edit by hand; changes here are overwritten. -->

# ci

> Instructions for AI coding agents working in this repository — read by Codex, Cursor, Copilot, Aider, Devin, Junie, Gemini and any tool that follows the [agents.md](https://agents.md) convention. Everything an agent needs is in this repository: this file and `./docs/`.

---

## What this tool does

**whuppi/ci** is the shared CI for whuppi's Flutter/Dart package repos: reusable workflows (consumers own thin caller stubs with the triggers; the jobs live here), composite actions (`setup` provisions capabilities, `run` runs a Makefile target, `make-target` is the two in one; `run-classes` and `resolve-runners` decide a run's row classes and machines once; `release-tool`, `shared-pins` and `upgrade-pr` run the shared release, pin and upgrade scripts from the action cache; `debug-ssh`), and a pinned, sha256-verified tool supply chain (`tool/versions.env` + `tool/fetch_verified.sh`). Releases are immutable version tags cut from `CHANGELOG.md` by `self-release.yml`, which stamps every internal `@main` ref to the release tag in a detached commit — consumers pin exact versions and upgrade through grouped Dependabot PRs tested by their own CI.

The architecture, design and reference docs for this code live in `./docs/`. They are the authority on how it is shaped.

---

## Build and test commands

Run these after every code change. A failing test or analyzer error means the task is not done: never silence it with `// ignore:`, `# noqa` or `--no-verify`; fix the cause.

```bash
# Setup
make hooks        # activate git hooks (once after cloning)
make check        # changelog shape, shell lint, workflow and action rules, support model, every offline test

# Individual gates
make lint-shell   # shellcheck + bash-3.2 + BSD-portability scans (tool/lint_shell.sh)
make lint-actions # YAML parse + actionlint + zizmor + workflow rules + action rules
make support      # the support model's check; make support-write regenerates its blocks
make test-tools   # every *_test.sh, the Mac runner's tests and the support tool's Dart tests
make pins-check   # HEAD every pinned asset — flags a pruned pin before it breaks a build
```

---

## Code style

- Match the existing code in this repository first: naming, comment density, file layout, idiom.
- A comment explains only what the code cannot say: an invariant, a constraint, a surprising choice that matters, a foot-gun. Never history, dates, doc section numbers, or the code restated in English.
- A rename sweeps every reference in one pass — code, docs, comments, tests, configs — until a search for the old name finds nothing.
- No `TODO` in place of a fix, no empty methods, no placeholder comments.

---

## Tool-specific notes

**Internal refs on `main` say `@main` — never a version tag.** `self-release.yml` stamps them to the exact tag in a detached release commit; a hand-written tag would freeze internals at an old release. `self-check.yml`'s internal-refs-are-main job fails the PR if you do it.

**Never hand-tag `main`.** Releases are cut by merging a changelog PR (new top heading in `CHANGELOG.md`); the tag must point at the stamped detached commit.

**Composite actions read repo files via `$GITHUB_ACTION_PATH`**, never the consumer workspace — capabilities are three levels up from the root, every other action two.

**Every downloaded binary goes through `tool/fetch_verified.sh`** (fail-closed sha256), pinned in `tool/versions.env`, whose ONLY writer is `set_kv` in `tool/ci/upgrade.sh` (lint-enforced). Consumers' Flutter SDK + lockfiles are theirs (reusable upgrade-check bumps them); the tool pins here are bumped by `self-upgrade.yml`.

**The canonical git hooks live in `hooks/`** and are stamped into consumer repos by the workspace — edit them here, restamp everywhere. Same for `tool/commit-types.txt`.

**Docs:** `docs/ARCHITECTURE.md` (where things live, consumption, the file and ref stamps, time limits, setting up), `docs/UPDATING.md` (who bumps what, release mechanics, adding a capability), `docs/CAPABILITY_ROADMAP.md` (shared vs consumer-side, planned), `docs/SUPPORT.md` (generated: what is supported and how each claim is proven). A release's migration steps are the arrow lines of its `CHANGELOG.md` entry.

---

## Data, secrets and gitignore

`.gitignore` already covers:

- `data/.env` and every other `.env` flavor (only `.env.example`, `.env.template` and `.env.sample` are committed)
- `data/auth/` (captured tokens, cookies, OAuth credentials)
- `data/db/*.sqlite*` (full app state)
- `cookies*.json`, `*.token`, `*.pem`, `*.key`
- `output/`, `debug/`, `logs/`, `cache/`

Never commit a sensitive file even if it is somehow not ignored — tell the maintainer instead. The ignore file is a second line of defense, not the only check.

---

## Working with AI agents

- **Run the test suite before claiming a task is done.** Always.
- **Fix what you find.** A `TODO` is not a fix: fix it in this pass or tell the maintainer.
- **No backwards-compatibility shims** for code that has not shipped. Code assumes the latest schema and contracts; migrations handle old data once.
- **No refactoring "for cleanliness" without a stated reason.** Suggest it before changing surrounding code.
- **No AI co-author lines in commits.** The maintainer is the author.
- **Never force-push a protected branch** (`prod`, `main`, `dev`), and never skip pre-commit hooks.
