# Contributing

Contributions are welcome. Every package that pins a release of this repository runs what lands here, so a change is reviewed against those users and not only against this repository.

## Set up

```bash
git clone https://github.com/whuppi/ci.git
cd ci
make hooks     # activates commit-msg and pre-commit (run once)
make check     # the full local gate
```

**You need:** bash, git, and `yq` or python3 with PyYAML for the YAML parse. `shellcheck` and `actionlint` make the local gate stricter when installed; CI enforces them (and zizmor) regardless.

## Before you open a pull request

Run `make check`. It runs the changelog shape check, the shell lint (`tool/lint_shell.sh`: shellcheck, bash-3.2 scan, BSD-coreutils scan, workflow-shell check, `versions.env` single writer, no inline suppressions, pipes read to the end, a total time limit on every fetch), the workflow and action YAML parse, actionlint, zizmor, the workflow rules (`tool/lint_workflows.sh`), the action rules (`tool/ci/lint_actions.sh`), the support model's check and every offline test. It must pass. Fix the cause of a finding; do not suppress it.

## How a pull request moves

All pull requests target `main`. This repository has no dev/prod chain: consumers pin release tags, so the tag is the promotion gate.

```
your branch ──PR──► main
                     ↓ CI: self-pr-checks (title, workflow lint, changelog),
                     ↓     self-check (action YAML, action rules, tool tests,
                     ↓      pin availability, internal-refs-are-@main, rows)
                     ↓ PR title: Conventional Commits (feat: / fix: / etc.)
                     ↓ squash-merge when green
                     ↓ a release reaches consumers only when the maintainer
                       cuts one (changelog PR → self-release)
```

Merging to `main` ships nothing by itself, because consumers pin `@vX.Y.Z`. A bad merge cannot break anyone until a release is cut, and each consumer adopts a release through its own tested Dependabot pull request.

## Rules that fail a pull request

- **Internal refs say `@main`, never a version tag.** `self-release.yml` stamps them at release; `self-check.yml` rejects hand-written tags.
- **Every `run:` step is bash** (a `shell: bash` on the step or in the workflow defaults), bash 3.2 and BSD-portable, as the header of `tool/lint_shell.sh` says.
- **Untrusted event data flows through `env:`**, never interpolated as `${{ }}` inside a `run:` block.
- **Third-party actions are SHA-pinned** with a version comment. Only `whuppi/ci/*` refs may use a tag or branch (the zizmor `ref-pin` policy).
- **`tool/versions.env` is written only by `set_kv`** in `tool/ci/upgrade.sh`. It is a sourced file, so an unvalidated write would run code.
- **A workflow holds no logic.** A `run:` block calls a tested script, a job with steps is named `<kind>: <what>`, and a row is generated from `tool/support.yaml`, never typed (`tool/lint_workflows.sh`).
- **Every wait has a limit.** A job with steps states `timeout-minutes`, a check of `tool/support.yaml` states `timeout`, a script declares each wait's limit once in the block at its top with a test that lets it expire, `bounded` is the one way to end a command, and every `curl` has `--max-time`. `docs/ARCHITECTURE.md`, "Time limits", has the levels.

## Where a change goes

| Change | Where |
|---|---|
| a new capability | `actions/capabilities/<name>/action.yml`, wired into `setup` as an `if:`-gated call; the steps are in [`docs/UPDATING.md`](docs/UPDATING.md) |
| a new reusable workflow | `.github/workflows/`, `workflow_call` only, since consumers own the triggers and the concurrency |
| a git hook or a commit type | `hooks/` or `tool/commit-types.txt`, the canonical copies |

whuppi copies the hooks and commit types into its own repositories with a script that is not part of this repository. The files in `tool/stamped-files.txt` have a public copy tool here: `tool/stamp.sh` copies them from the release tag a package pins, and this repository holds the canonical copy of each.

## Releases

The maintainer cuts them: a pull request adds a new top heading to `CHANGELOG.md`, and `self-release.yml` stamps, tags and publishes the release. The steps, and the rule never to tag by hand, are in [`docs/UPDATING.md`](docs/UPDATING.md). The model is in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).
