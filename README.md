# whuppi/ci

Shared GitHub Actions for Flutter and Dart package repositories: composite actions that set up a machine and run a Makefile target, reusable workflows for pull request checks, releases, upgrades and triage, a pinned and sha256-verified tool supply chain, and a controller for macOS jobs on your own Mac. A repository uses it the way it uses any action: it names a release tag, and upgrades when it chooses.

Your `Makefile` stays the one source of truth for what CI runs, so the same command runs on your machine and on a runner.

## Using this outside whuppi

whuppi wrote this for its own packages and publishes it as it is. The actions work for any owner today. Part of the reusable workflows and the macOS controller are tied to whuppi. This table is the short version; the details are in the code the rows name.

| Part | For a repository of another owner |
|---|---|
| `actions/make-target`, `setup`, `run`, `matrix-filter`, `release-tool`, `debug-ssh`, `resolve-runners` and every capability | Works. Call it as `whuppi/ci/actions/<name>@vX.Y.Z`. Nothing in them checks the owner. |
| `pr-checks.yml`, `release.yml`, `upgrade-check.yml`, `auto-close.yml`, `absorbed-failures.yml`, `unattended-failures.yml` | Work. Some check out `whuppi/ci` at the tag you pin, as the workflows themselves say. `release.yml` needs the secret `pub-credentials`. `auto-close.yml` mentions `@chaudharydeepanshu` unless you pass `maintainers-mention`. |
| `labels.yml`, `retry.yml`, `triage.yml`, `cache-cleanup.yml`, `registry-cache-prune.yml` | Start and do nothing. Each job runs only when `github.repository_owner == 'whuppi'`, and in a reusable workflow that is the owner of the calling repository. |
| The files a package carries in `tool/` (`tool/stamped-files.txt`) | No script in this repository copies them. whuppi copies them with a private tool. You copy them by hand from the release tag you pin; `pr-checks.yml` then fails a pull request whose copy differs from that tag. |
| `mac-runner/` | Works for an organization you own, with names that say `whuppi` (the `--org` default, the image names, the runner label). See `mac-runner/README.md`. |
| This repository's own release (`self-release.yml`) and upgrade (`self-upgrade.yml`) | Run for whuppi only. A fork does not release itself, and its internal references keep pointing at `whuppi/ci`. |

A fork that wants the skipped workflows to run edits the `if: github.repository_owner == 'whuppi'` lines by hand. A fork that wants its own actions used instead of `whuppi/ci`'s edits every `whuppi/ci` reference: `tool/ci/check_internal_refs.sh` insists on that exact name.

## Start

A package's own workflow hands a row to `make-target`. A row is a JSON object: `make` names the make target and the other keys name the capabilities it needs. Replace `vX.Y.Z` with a release tag from the [releases page](https://github.com/whuppi/ci/releases); there is no moving major tag.

```yaml
  test-web:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/make-target@vX.Y.Z
        with:
          row: '{"make":"test-web","chrome":true,"headless-display":true}'
```

A matrix job passes its row whole with `row: ${{ toJSON(matrix) }}`. Every key of the row that `tool/row_keys.txt` lists reaches its capability; a key the file does not list fails the step, unless the caller names it in `row-extra-keys`.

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
      - uses: whuppi/ci/actions/make-target@vX.Y.Z
        with:
          row: ${{ toJSON(matrix) }}
```

A reusable workflow is called from a thin stub that owns the triggers and the `concurrency` group and grants the permissions of the callee's jobs:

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
    uses: whuppi/ci/.github/workflows/pr-checks.yml@vX.Y.Z
```

A package that wants a support model writes `tool/support.yaml` and runs the support tool, a Dart package in `tool/support_matrix/` (its README, sections 2 and 3, has a complete small model and the commands):

```sh
dart pub get --directory=tool/support_matrix
dart run tool/support_matrix/bin/support_matrix.dart check
```

## What you get

### Actions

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
| `actions/upgrade-pr` | keeps one pull request per kind of automatic upgrade | an upgrade job |
| `actions/capabilities/<name>` | sets up one thing: a JDK, a browser, an emulator, a cache | `setup` and `run`; three consumers call some directly |

### Capabilities

A capability is switched on by a key in the row. `tool/row_keys.txt` lists every key and its default.

| Folder | Sets up |
|---|---|
| `actions/capabilities/android-emulator` | an Android emulator, API levels 21 to 37.0, and runs the script in it |
| `actions/capabilities/chrome` | pinned Chrome and ChromeDriver, hash-verified |
| `actions/capabilities/fat-volume` | a FAT32 or exFAT volume the run can write to |
| `actions/capabilities/firefox` | pinned Firefox and geckodriver, hash-verified |
| `actions/capabilities/free-disk-space` | disk on a Linux runner that a large build needs |
| `actions/capabilities/fvm` | the pinned FVM tool and the Flutter SDK of `.fvmrc` |
| `actions/capabilities/gradle-cache` | a cache of Gradle downloads |
| `actions/capabilities/headless-display` | a virtual display on Linux |
| `actions/capabilities/hw-accel` | hardware acceleration for emulators (KVM on Linux) |
| `actions/capabilities/ios-simulator` | an iOS simulator, on a runtime you name |
| `actions/capabilities/java` | a JDK for Android builds |
| `actions/capabilities/linux-packages` | Ubuntu packages a job needs |
| `actions/capabilities/linux-vm` | an old Linux (Ubuntu 20.04) under KVM, to run a row in |
| `actions/capabilities/pods-cache` | a cache of CocoaPods |
| `actions/capabilities/prebuilt` | an artifact built from vendored source, cached by its revisions |
| `actions/capabilities/registry-cache` | a cache stored in the GitHub Container Registry |
| `actions/capabilities/rust` | the pinned Rust toolchain and its caches |
| `actions/capabilities/safari` | Safari with remote automation on, macOS only |
| `actions/capabilities/xcode-cache` | a cache of Xcode derived data |

`registry-cache` (used with `cache-backend: ghcr` on `make-target`) is for **public repositories only**: it refuses to run in a private one. The package GHCR creates on a repository's first push (`ghcr.io/<owner>/<repo>/cache`) starts **private**, even for a public repository. The owner sets it to Public once in the package's settings (no API exists); after that, storage and Actions pulls are free and uncapped. Jobs that save need `packages: write`.

### Reusable workflows

A consumer's `.github/workflows/*.yml` are thin callers that own the triggers and the concurrency; the jobs live here. The last column says whether the workflow does anything for an owner other than whuppi.

| Reusable workflow | What it does | Caller trigger | Other owners |
|---|---|---|---|
| `pr-checks.yml` | commit-title, promotion chain, changelog sanity, workflow and shell lint | `pull_request` | works |
| `triage.yml` | auto-label and assign, revoke the `test-` labels | `issues`, `pull_request_target` | skipped |
| `auto-close.yml` | resolved-issue lifecycle | `issues`, `issue_comment`, `schedule` | works |
| `labels.yml` | sync labels to `tool/labels.json` plus a package's own `labels.extra.json` in its `.github` folder | `push` (the labels files) | skipped |
| `retry.yml` | one auto-retry of a failed run | `workflow_run` | skipped |
| `absorbed-failures.yml` | one issue that records every failure the retry absorbed | `schedule`, `workflow_dispatch` | works |
| `unattended-failures.yml` | one issue while the newest schedule or development-branch push run of a workflow is red; it closes when they are green | `schedule`, `workflow_dispatch` | works |
| `upgrade-check.yml` | Flutter-SDK and lockfile refresh PRs | `schedule` | works |
| `release.yml` | gate, discover, publish to pub.dev | `push` (changelog) | works |
| `cache-cleanup.yml` | delete a closed PR's caches (keeps the quota for the default branch) | `pull_request` (closed) | skipped |
| `registry-cache-prune.yml` | delete old versions of the ghcr cache package (`registry-cache` retention) | `schedule`, `workflow_dispatch` | skipped |
| `mac-runner-selftest.yml` | prove the organization's own Mac runner: the pick, a job in a throwaway VM, its network limits (`mac-runner/README.md`) | `workflow_dispatch` | runs in this repository only |

### Tools

| Where | What it is |
|---|---|
| `tool/versions.env` | the pins of fvm, Chrome, bore, zizmor and actionlint; every binary is sha256-verified through `tool/fetch_verified.sh` before it runs |
| `tool/stamped-files.txt` | the list of files a package carries as exact copies: the gates (`tool/lint_shell.sh`, `tool/analyze_core.sh` and others), `tool/labels.json`, `tool/words_guard.sh`, `tool/words.tsv` and the support tool `tool/support_matrix/` |
| `hooks/`, `tool/commit-types.txt` | the git hooks and the commit types a package uses |
| `mac-runner/` | runs the organization's macOS jobs in throwaway virtual machines on its own Mac (`mac-runner/README.md`) |

## How a version reaches a package

Releases are immutable version tags cut from `CHANGELOG.md`. Merging a pull request that adds a new top heading makes `self-release.yml` cut the tag, or `make release` does it locally. There is no moving major tag: it would change under every consumer at once, untested. A consumer pins an exact version everywhere and upgrades on its own: Dependabot opens one grouped pull request that bumps every `whuppi/ci` ref together, and that pull request runs the consumer's own CI before it merges. An old pin keeps working.

`MAJOR` means a consumer must change its caller stubs or its Makefile contract. `MINOR` is additive (a new capability, input or workflow). `PATCH` is fixes and pin bumps.

Pinning `@vX.Y.Z` is self-consistent: this repository's own internal refs are stamped to the same tag at release, so nothing resolves to another version. How the stamp works is in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md). Who owns and who bumps each pin is the table in [`docs/UPDATING.md`](docs/UPDATING.md).

## This repository

`main` plus version tags: there is no dev/prod promotion chain, since consumers pin tags and a promotion chain would guard nothing here. This differs on purpose from whuppi's own standard for its package repositories, which is not published.

`make check` runs the shell lint, the workflow and action YAML parse, actionlint and zizmor (the last two when installed; CI enforces them regardless), the action rules and every offline test. `make pins-check` sends a HEAD request to every pinned asset.

## Docs

| Doc | The question it answers |
|---|---|
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | Where does each thing live (local or CI-only, shared or specific), how do consumption, the file stamp and the ref stamp, and the release model fit together, and what is the setup of a new repository? |
| [`docs/UPDATING.md`](docs/UPDATING.md) | Who bumps which pin, how is a capability added, an interface changed, a release cut? |
| [`docs/CAPABILITY_ROADMAP.md`](docs/CAPABILITY_ROADMAP.md) | What is shared, what stays with the consumer, what is planned? |
| [`mac-runner/README.md`](mac-runner/README.md) | How do I run macOS jobs on my own Mac? |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | How do I change this repository safely? |
| [`SECURITY.md`](SECURITY.md) | What is the supply-chain threat model? |
| [`docs/SUPPORT.md`](docs/SUPPORT.md) | What does this repository support, and how is each claim proven? |
