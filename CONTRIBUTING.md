# Contributing

Contributions are welcome. Every package that pins a release of this repository runs what lands here, so a change is reviewed against those users and not only against this repository.

## Set up

```bash
git clone https://github.com/whuppi/ci.git
cd ci
make hooks     # installs commit-msg and pre-commit into .git/hooks (run once)
make check     # the full local check
```

**You need:** bash, git, `shellcheck`, mikefarah's `yq` (the YAML parse also takes python3 with PyYAML), `actionlint`, `pipx` (it runs zizmor) and a Dart SDK. `make check` fails and names the one that is missing.

The checks, each runnable alone while you work. `make check` runs all of them but `make pins-check`:

- `make lint-shell`: shellcheck and the bash-3.2 and BSD-portability scans (`tool/lint_shell.sh`).
- `make lint-actions`: YAML parse, actionlint, zizmor, the workflow rules and the action rules.
- `make support`: the support model's check; `make support-write` regenerates its blocks.
- `make test-tools`: every `*_test.sh`, the Mac runner's tests and the words guard.
- `make test-dart-tools`: the Dart tests of the support tool and the doc-samples tool.
- `make pins-check`: a HEAD request to every pinned asset, which flags a pruned pin before it breaks a build. It needs the network.

## Before you open a pull request

Run `make check`. It runs the changelog shape check, the shell lint (`tool/lint_shell.sh`: shellcheck, bash-3.2 scan, BSD-coreutils scan, workflow-shell check, `versions.env` single writer, no inline suppressions, pipes read to the end, a total time limit on every fetch), the workflow and action YAML parse, actionlint, zizmor, the workflow rules (`tool/lint_workflows.sh`), the action rules (`tool/ci/lint_actions.sh`), the support model's check and every offline test. It must pass. Fix the cause of a finding; do not suppress it.

Beyond the check:

- Run the tests after every change. A failing test or analyzer error means the work is not done.
- Never silence a finding with `// ignore:`, `# noqa` or `--no-verify`, and never skip the git hooks.
- Never force-push `main`.
- Never commit a secret or a sensitive file, even one the ignore file does not catch; tell the maintainer instead.
- Do not add AI co-author lines to commits. The maintainer is the author.

## Code style

- Match the existing code: naming, comment density, file layout, idiom.
- A comment explains only what the code cannot say: an invariant, a constraint, a surprising choice that matters, a foot-gun. Never history, dates, doc section numbers, or the code restated in English.
- A rename sweeps every reference in one pass (code, docs, comments, tests, configs) until a search for the old name finds nothing.
- No `TODO` in place of a fix, no empty methods, no placeholder comments. Fix what you find in the same change, or tell the maintainer.
- No backwards-compatibility shims for code that has not shipped.
- No refactoring "for cleanliness" without a stated reason. Suggest it before you change the surrounding code.

## How a pull request moves

All pull requests target `main`. This repository has no dev/prod chain: repositories pin release tags, so a tag is what promotes a change.

```
your branch ──PR──► main
                     ↓ CI: checks (title, workflow lint, changelog,
                     ↓     action YAML, action rules, tool tests,
                     ↓      pin availability, internal-refs-are-@main, rows)
                     ↓ PR title: Conventional Commits (feat: / fix: / etc.)
                     ↓ squash-merge when green
                     ↓ a release reaches repositories only when the maintainer
                       cuts one (changelog PR → self-release)
```

Merging to `main` ships nothing by itself, because repositories pin `@vX.Y.Z`. A bad merge cannot break anyone until a release is cut, and each repository adopts a release through its own tested Dependabot pull request.

## Rules that fail a pull request

- **A person authors every commit and answers for it.** No tool is the author, the committer, or named in a trailer ([`docs/COMMIT_PEOPLE.md`](docs/COMMIT_PEOPLE.md)).
- **Internal refs say `@main`, never a version tag.** `self-release.yml` stamps them at release; `checks.yml` rejects hand-written tags.
- **Every `run:` step is bash** (a `shell: bash` on the step or in the workflow defaults), bash 3.2 and BSD-portable, as the header of `tool/lint_shell.sh` says.
- **Untrusted event data flows through `env:`**, never interpolated as `${{ }}` inside a `run:` block.
- **Third-party actions are SHA-pinned** with a version comment. Only `whuppi/ci/*` refs may use a tag or branch (the zizmor `ref-pin` policy).
- **`tool/versions.env` is written only by `set_kv`** in `tool/ci/upgrade.sh`. It is a sourced file, so an unvalidated write would run code.
- **A workflow holds no logic.** A `run:` block calls a tested script, a job with steps is named `<kind>: <what>`, and a row is generated from `tool/support.yaml`, never typed (`tool/lint_workflows.sh`).
- **Every wait has a limit.** A job with steps states `timeout-minutes`, a check of `tool/support.yaml` states `timeout_minutes`, a script declares each wait's limit once in the block at its top with a test that lets it expire, `bounded` is the one way to end a command, and every `curl` has `--max-time`. `docs/ARCHITECTURE.md`, "Time limits", has the levels.

## Where a change goes

| Change | Where |
|---|---|
| a new capability | `actions/capabilities/<name>/action.yml`, wired into `setup` as an `if:`-gated call; the steps are in [`docs/UPDATING.md`](docs/UPDATING.md) |
| a new reusable workflow | `.github/workflows/`, `workflow_call` only, since repositories own the triggers and the concurrency |
| a git hook | `tool/ci/check_commit_msg.sh` or `tool/ci/check_tracked.sh`; the installer is `tool/ci/install_hooks.sh` |
| a commit type | `tool/commit-types.txt`, the canonical copy |

A package never holds a copy of a tool in this repository: it runs the tool of the release it pins through `tool/ci_tool.sh` (see `docs/ARCHITECTURE.md`), so a change to a tool here reaches a package only through a release and the pin that moves to it. The git hooks are not copied either: each clone installs them with `make hooks`, and they call their tools at the pinned version. `tool/commit-types.txt` holds the commit types. A package reads it from the release it pins and keeps its own file only to override it.

## Releases

The maintainer cuts them: a pull request adds a new top heading to `CHANGELOG.md`, and `self-release.yml` stamps, tags and publishes the release. The steps, and the rule never to tag by hand, are in [`docs/UPDATING.md`](docs/UPDATING.md). The model is in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).
