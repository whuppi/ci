# whuppi/ci

Shared CI for whuppi's Flutter/Dart package repos. Four things live here:

- **Reusable workflows**: a consumer's `.github/workflows/*.yml` are thin
  callers that own the triggers and concurrency; the jobs live here.
- **Composite actions**: `make-target` sets up capabilities (Chrome, an
  emulator, an Xcode cache…) and runs a Makefile target, so the Makefile stays
  the single source of truth for what CI runs, the same locally and in CI.
  The table below lists every folder under `actions/`.
- **A pinned-tool supply chain**: `tool/versions.env` pins fvm, Chrome, bore,
  zizmor, and actionlint; every binary is sha256-verified through
  `tool/fetch_verified.sh` before it runs.
- **A runner controller**: `mac-runner/` runs the organization's macOS jobs in
  throwaway virtual machines on its own Mac (`mac-runner/README.md`).

### The actions

| Folder | What it does | Who calls it |
|---|---|---|
| `actions/make-target` | takes a row, runs `setup`, then `run` | a consumer |
| `actions/setup` | sets up every capability the row names | a consumer that needs steps of its own between `setup` and `run`; `make-target` |
| `actions/run` | runs the row's make target, on the direct, emulator or `linux-vm` path, then the cache saves | the same; `make-target` |
| `actions/matrix-filter` | decides whether a full-test row runs, and which classes a run includes | a consumer |
| `actions/release-tool` | runs the shared `tool/ci/release.sh` from the action cache | a consumer; `release.yml`, `self-release.yml` |
| `actions/debug-ssh` | opens SSH into a runner through a bore tunnel | a consumer |
| `actions/resolve-runners` | picks the organization's own Mac or a hosted runner for each macOS label | a consumer's first job; `self-check.yml` |
| `actions/shared-pins` | raises the pins every consumer shares | only the reusable `upgrade-check.yml` |
| `actions/capabilities/<name>` | sets up one thing: a JDK, a browser, an emulator, a cache | `setup` and `run`; three consumers call some directly |

## Consuming

| Reusable workflow | What it does | Caller trigger |
|---|---|---|
| `pr-checks.yml` | commit-title, promotion chain, changelog sanity, workflow+shell lint | `pull_request` |
| `triage.yml` | auto-label + assign, revoke stale `ready-to-test` | `issues`, `pull_request_target` |
| `auto-close.yml` | resolved-issue lifecycle | `issues`, `issue_comment`, `schedule` |
| `labels.yml` | sync labels to `.github/labels.json` | `push` (labels.json) |
| `retry.yml` | one auto-retry of a failed run | `workflow_run` |
| `absorbed-failures.yml` | one issue that records every failure the retry absorbed | `schedule`, `workflow_dispatch` |
| `unattended-failures.yml` | one issue while the newest schedule or development-branch push run of a workflow is red; it closes when they are green | `schedule`, `workflow_dispatch` |
| `upgrade-check.yml` | Flutter-SDK + lockfile refresh PRs | `schedule` |
| `release.yml` | gate → discover → publish to pub.dev | `push` (changelog) |
| `cache-cleanup.yml` | delete a closed PR's caches (keeps the quota for the default branch) | `pull_request` (closed) |
| `registry-cache-prune.yml` | delete old versions of the ghcr cache package (`registry-cache` retention) | `schedule`, `workflow_dispatch` |
| `mac-runner-selftest.yml` | prove the organization's own Mac runner: the pick, a job in a throwaway VM, its network limits (`mac-runner/README.md`) | `workflow_dispatch` |

`registry-cache` (used via `cache-backend: ghcr` on `make-target`) is for **public
repositories only** — it refuses to run in a private one. The package GHCR
creates on a repo's first push (`ghcr.io/<owner>/<repo>/cache`) starts
**private** even for a public repo; the owner flips it to Public once in the
package's settings (no API exists), after which storage and Actions pulls are
free and uncapped. Jobs that save need `packages: write`.

A caller stub owns the trigger and grants the callee's job permissions:

```yaml
name: PR Checks
on:
  pull_request:
    types: [opened, edited, synchronize, reopened]
    branches: [dev, prod]
permissions: {}
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  checks:
    permissions:
      contents: read  # grant the union of the callee jobs' permissions
    uses: whuppi/ci/.github/workflows/pr-checks.yml@v1.0.0
```

A consumer's own CI workflow hands `make-target` a row, a JSON object whose
keys name the make target and the capabilities:

```yaml
  test-web:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/make-target@v1.0.0
        with:
          row: '{"make":"test-web","chrome":true,"headless-display":true}'
```

A matrix job hands its row over whole. Every key of the row that
`tool/row_keys.txt` lists reaches its capability, and a key that file does not
list fails the step:

```yaml
    strategy:
      matrix:
        include:
          - { name: "Web Chrome",  runner: ubuntu-24.04, make: test-web, args: "BROWSER=chrome",  chrome: true }
          - { name: "Web Firefox", runner: ubuntu-24.04, make: test-web, args: "BROWSER=firefox", firefox: true }
    runs-on: ${{ matrix.runner }}
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/make-target@v3.7.0
        with:
          row: ${{ toJSON(matrix) }}
```

## The version contract

Releases are cut from `CHANGELOG.md` as immutable version tags (`v1.0.0`,
`v1.1.0`…): merge a PR that adds a new top heading and `self-release.yml` cuts
the tag automatically (or run `make release` locally). **There is no moving major tag** — a moving tag
would change under every consumer at once, untested. Consumers pin an exact
version everywhere and upgrade individually: Dependabot opens one grouped PR per
consumer bumping every `whuppi/ci` ref together, and that PR runs the consumer's
own CI before merge. An old pin keeps working forever.

`MAJOR` = a consumer must change its caller stubs or Makefile contract; `MINOR`
= additive (new capability/input/workflow); `PATCH` = fixes and pin bumps.

Pinning `@v1.2.0` is fully self-consistent: whuppi/ci's own internal refs are
stamped to the same tag at release, so nothing resolves to a stray version. How
that ref stamp works is a maintainer detail — see
[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Pins ownership

Who owns and who bumps each pin is the table in
[`docs/UPDATING.md`](docs/UPDATING.md).

## Repo model

`main` plus version tags — no dev/prod promotion chain. Consumers pin tags, not
branches, so a promotion chain guards nothing here. This is a deliberate
deviation from the workspace standard in `whuppi/docs/universal/repo-setup.md`
§2, which governs the package repos.

## Local gates

`make check` runs the shell lint, the workflow and action YAML parse, actionlint
and zizmor (the last two when installed; CI enforces them regardless), the
action rules and every offline test. `make pins-check` HEADs every pinned
asset.

## Docs

- `docs/ARCHITECTURE.md` — the where-each-thing-lives map (local vs CI-only vs
  shared vs specific), how consumption, the file stamp and the ref stamp, the release model,
  and the first-push runbook fit together.
- `docs/UPDATING.md` — maintenance recipes: who bumps what, adding a
  capability, editing the release script or hooks, cutting a release.
- `docs/CAPABILITY_ROADMAP.md` — shared vs deliberately consumer-side, plus
  what's planned.
- `CONTRIBUTING.md` / `SECURITY.md` — how to change this repo safely, and the
  supply-chain threat model.
