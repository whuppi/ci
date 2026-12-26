# whuppi/ci

Shared GitHub Actions for Flutter and Dart package repositories: composite actions that set up a machine and run a Makefile target, reusable workflows for pull request checks, releases, upgrades and triage, a pinned and sha256-verified tool supply chain, and a controller for macOS jobs on your own Mac. A repository uses it the way it uses any action: it names a release tag, and upgrades when it chooses.

Your `Makefile` stays the one source of truth for what CI runs, so the same command runs on your machine and on a runner.

## Using this outside whuppi

whuppi wrote this for its own packages and publishes it as it is. The actions, the reusable workflows, the tool wrapper and the macOS controller work for any owner: what is promised is that you use whuppi/ci from your own repositories at a release tag, with nothing of whuppi's in the way. This table is the short version; the details are in the code the rows name.

| Part | For a repository of another owner |
|---|---|
| `actions/row`, `actions/row-setup`, `actions/row-run`, `actions/plan`, `release-tool`, `debug-ssh` and every capability | Works. Call it as `whuppi/ci/actions/<name>@vX.Y.Z`. Nothing in them checks the owner. |
| `pr-checks.yml`, `pull-request.yml`, `release.yml`, `upgrade-check.yml`, `auto-close.yml`, `absorbed-failures.yml`, `unattended-failures.yml` | Work. Some check out `whuppi/ci` at the tag you pin, as the workflows themselves say. `release.yml` needs the secret `pub-credentials`; `upgrade-check.yml` needs the secret `CI_ACTIONS_TOKEN` only when called with `sweepActions: true`. `auto-close.yml` mentions no one unless you pass `maintainers-mention`. |
| `triage.yml`, `labels.yml`, `retry.yml`, `cache-cleanup.yml`, `registry-cache-prune.yml` | Work, and no job runs in a fork. `triage.yml` assigns no one unless you pass `assignee` (this repository passes its own `assignee` from the organization variable `DEFAULT_ASSIGNEE`). |
| The tools of whuppi/ci a package runs (`tool/ci_tool.sh`, the one file a package commits) | `tool/ci_tool.sh` fetches the release your workflows pin into `.ci-tool/` once and runs the tool from there; `pr-checks.yml` fails a pull request whose `tool/ci_tool.sh` differs from that release. |
| `mac-runner/` | Works for an organization you own: `--org` is required and every name says `mac-runner` or `mac`. See `mac-runner/README.md`. |
| This repository's own release (`self-release.yml`) and upgrade (`self-upgrade.yml`) | Runs only in `whuppi/ci` itself: the workflows test the repository's name. |

A fork of this repository is not promised a release of its own: the internal references say `whuppi/ci` on purpose, because the tag is the compatibility unit. A fork that wants to release itself edits `tool/ci/check_internal_refs.sh` (the guard that insists on that exact name) and `tool/ci/release_hooks.sh` (the stamp that rewrites it at release), plus the `self-*` workflows.

### What an owner needs

- Caller workflows of its own that hand rows to the actions or call the reusable workflows at a release tag (Start, below).
- The tools: copy `tool/ci_tool.sh` from the release your workflows pin into the package's `tool/` once (a checkout of this repository at that tag has it; from then on the upgrade pull request of `upgrade-check.yml` replaces it when it moves the pin), add `.ci-tool/` to `.gitignore`, and call each tool as `bash tool/ci_tool.sh <tool path>`, for example `bash tool/ci_tool.sh tool/lint_shell.sh` (`tool/ci_tool.sh` says how the release is found and fetched). The package's Makefile names the tools it calls.
- The secrets by name: `pub-credentials` for `release.yml` (the pub.dev credential), `CI_ACTIONS_TOKEN` only for the `upgrade-check.yml` action sweep. Everything else runs on `GITHUB_TOKEN`.
- Organization variables: none to create by hand. The Mac controller writes its own `OWN_RUNNER_<NAME>` and `actions/plan` reads them; a repository without such variables behaves as if the Mac controller were not there.
- The labels: `labels.yml` syncs every label of `tool/labels.json`; the automations act on `test-base`, `test-pairwise`, `test-ahead`, `test-sample`, `test-all` (pull requests), `fix-released` and `kept-open` (auto-close) and `hosted-runners` (a pull request that stays on hosted runners).

## Start

A package's own workflow hands a row to `actions/row`. A row is a JSON object: `make` names the make target, `timeout_minutes` its limit in minutes, and the other keys name the capabilities it needs. Replace `vX.Y.Z` with a release tag from the [releases page](https://github.com/whuppi/ci/releases); there is no moving major tag.

```yaml
  test-web:
    runs-on: ubuntu-24.04
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/row@vX.Y.Z
        with:
          row: '{"make":"test-web","timeout_minutes":20,"chrome":true,"headless-display":true}'
```

A matrix job passes its row whole with `row: ${{ toJSON(matrix) }}`. Every key of the row that `tool/row_keys.txt` lists reaches its capability; a key the file does not list fails the step, unless the caller names it in `row-extra-keys`. A list in a row (vendor paths, cache paths, packages) is words separated by spaces. A list splits at any whitespace, so an entry can hold no space. `row-overrides` is a JSON object whose keys win over the row's, for what only the run knows. It may name only the keys that change how a run caches (`cache-save`, `rust-cache`, `rust-cache-save`, `artifact-cache`, `artifact-cache-save`, `registry-cache-fresh` and `pods-cache-fresh`), since an override of what a row proves would make its name and the support table untrue. For example, `row-overrides: '{"cache-save":${{ github.event_name != ''pull_request'' }}}'` saves caches on a push and never on a pull request. `row-run` ends the make target at the row's `timeout`, less what setup used, as a failed step that names it; a row without `timeout` is refused. The job's own `timeout-minutes` holds the same number, as the last guard.

```yaml
    strategy:
      matrix:
        include:
          - { name: "Web Chrome",  runner: ubuntu-24.04, make: test-web, timeout_minutes: 20, args: "BROWSER=chrome",  chrome: true }
          - { name: "Web Firefox", runner: ubuntu-24.04, make: test-web, timeout_minutes: 20, args: "BROWSER=firefox", firefox: true }
    runs-on: ${{ matrix.runner }}
    timeout-minutes: ${{ matrix.timeout_minutes }}
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/row@vX.Y.Z
        with:
          row: ${{ toJSON(matrix) }}
```

A reusable workflow is called from a thin stub that owns the triggers and the `concurrency` group and grants the permissions of the callee's jobs:

```yaml
name: Pull request
on:
  pull_request:
    types: [opened, synchronize, reopened, edited]
    branches: [dev, prod]
permissions: {}
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  pull-request:
    name: "static: Pull request"
    permissions:
      contents: read  # grant the union of the callee jobs' permissions
    uses: whuppi/ci/.github/workflows/pull-request.yml@vX.Y.Z
  gate:
    name: "gate: Pull request${{ github.base_ref && format(' into {0}', github.base_ref) || '' }}"
    needs: [pull-request]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    permissions: {}
    steps:
      - uses: whuppi/ci/actions/gate@vX.Y.Z
        with:
          needs: ${{ toJSON(needs) }}
```

Every package has this workflow, as it stands here: it judges what the pull request itself says (its title, its branches, the rules of its base branch), and an edit of the title or of the base branch starts it alone. The checks workflow, with the rows, calls `pr-checks.yml` the same way from one of its static jobs and never runs on `edited`.

### What a merge needs

Every protected branch requires the same two gates: the gate of the checks workflow, which needs every other job of that workflow, the reusable `pr-checks.yml` jobs among them, and the gate of the pull request workflow, which needs the `pull-request.yml` jobs. On a pull request a gate's name ends with the base branch (`gate: Checks into dev`), and a branch requires the names that end with its own. GitHub's required checks read the newest run of a workflow on a commit, so a gate judged for one branch never answers for another, and no run of a workflow judges less than its gate's name says ([why](docs/ARCHITECTURE.md#what-a-gates-name-says)). The branches differ in two things. The classes a run takes: a pull request to the production branch takes every class, and any other branch takes the base and portability rows (`actions/plan`); the same checks on every branch mean that the classes decide what a branch proves, never what it must pass. And the merge method: a promotion into the production branch takes a merge commit, and a pull request into any other branch a squash merge ([why](docs/ARCHITECTURE.md#merge-rules)).

The checks live in repository rulesets, which a pull request's own token can read: one for each branch, the same but for the branch in the gates' names and the merge method. The `Required checks` job of `pull-request.yml` compares the target branch's rules with the names the tree computes, in both directions, and fails on a line for each mismatch: a required name with no job, which would wait forever, and a computed name with no rule, which nobody must pass. Every page of the rules is read. The review rule comes from the repository's `.github/reviews.yml`, the merge method from the branch, and the same `Required checks` job compares the live `pull_request` rule with the one the tree prints. A branch with no rules fails until the ruleset is applied. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#merge-rules) gives the rules, who reviews, who is exempt and how a maintainer is added. The same rulesets also refuse a force push (`non_fast_forward`) and a delete (`deletion`) on every branch it names, so the classic branch protection need not carry them. The `Required checks` job fails a branch whose active rules lack either. Applying it is one act, by an admin. Print the rulesets from a checkout of `whuppi/ci` at the tag you pin, for your package's tree:

```sh
bash tool/ci/print_ruleset.sh /path/to/your/package dev prod | while read -r ruleset; do
  gh api --method POST repos/OWNER/REPO/rulesets --input - <<< "$ruleset"
done
```

The branch names are inputs of `pull-request.yml`: `prod-branch` (default `prod`), `dev-branch` (default `dev`) and `hotfix-prefix` (default `hotfix/`). The promotion chain reads all three, and `actions/plan` reads `prod-branch`, so a renamed production branch changes both at once.

A package that wants a support model writes `tool/support.yaml` and runs the support tool through its one entry, `tool/support_matrix/support.sh`, which runs the Dart package beside it from its own folder (the README of that folder, sections 2 and 3, has a complete small model and the commands):

```sh
bash tool/ci_tool.sh tool/support_matrix/support.sh check
```

A package that wants the Dart samples of its documents proven keeps their code in files under `test/doc_samples/` and runs the doc-samples tool ([how to add a sample](tool/doc_samples/README.md), [how to adopt it](docs/UPDATING.md#adopting-the-doc-samples-tool)):

```sh
bash tool/ci_tool.sh tool/doc_samples/doc_samples.sh check
```

## What you get

### Actions

| Folder | What it does | Who calls it |
|---|---|---|
| `actions/row` | takes a row, runs `actions/row-setup`, then `actions/row-run` | a repository |
| `actions/row-setup` | sets up every capability the row names | a repository that needs steps of its own between `row-setup` and `row-run`; `row` |
| `actions/row-run` | runs the row's make target, on the direct, emulator or `linux-vm` path, then the cache saves | the same; `row` |
| `actions/plan` | decides what a run takes: the sorted JSON array `jobs` of the plan table's job ids its row classes name, which each generated rows job's `if` checks for its own id; `runners`, one JSON object per hosted label that a job reads as `fromJSON(needs.<plan job>.outputs.runners)[<label>]`, the label itself or an own Mac standing in for it; `unread`; and `classes`, which `actions/plan/check_classes.sh` in `checks.yml` reads, to be dropped when no reader is left | a repository; `checks.yml`; `mac-runner-selftest.yml` |
| `actions/release-tool` | runs the shared `tool/ci/release.sh` from the action cache | a repository; `release.yml`, `self-release.yml` |
| `actions/debug-ssh` | opens SSH into a runner through a bore tunnel | a repository |
| `actions/shared-pins` | raises the pins every repository shares | only the reusable `upgrade-check.yml` |
| `actions/upgrade-pr` | keeps one pull request per kind of automatic upgrade | an upgrade job |
| `actions/gate` | judges a gate job's needed jobs against the plan and names each one that fails: a job the plan lists must succeed (skipped only when a job it waits for did not succeed), a job it does not list must be skipped, a static job must succeed, and a plan that did not succeed fails | a repository's gate job, with `needs: ${{ toJSON(needs) }}` and `jobs: ${{ needs.plan.outputs.jobs }}`; the gate needs `plan`, and reads `tool/support.plan.json` from the workspace, so it runs after the checkout step |
| `actions/capabilities/<name>` | sets up one thing: a JDK, a browser, an emulator, a cache | `row-setup` and `row-run`; three repositories call some directly |

### Capabilities

A capability is switched on by a key in the row. `tool/row_keys.txt` lists every key and its default.

| Folder | Sets up |
|---|---|
| `actions/capabilities/android-emulator` | an Android emulator, API levels 21 to 37.0, and runs the script in it; a pinned Firefox for Android with the storage persist() prompt answered |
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
| `actions/capabilities/artifact-cache` | an artifact built from vendored source, cached by its revisions |
| `actions/capabilities/registry-cache` | a cache stored in the GitHub Container Registry |
| `actions/capabilities/rust` | the pinned Rust toolchain and its caches |
| `actions/capabilities/safari` | Safari with remote automation on, macOS only |
| `actions/capabilities/xcode-cache` | a cache of Xcode derived data |

`registry-cache` (used with `cache-backend: ghcr` on `actions/row`) is for **public repositories only**: it refuses to run in a private one. The package GHCR creates on a repository's first push (`ghcr.io/<owner>/<repo>/cache`) starts **private**, even for a public repository. The owner sets it to Public once in the package's settings (no API exists); after that, storage and Actions pulls are free and uncapped. Jobs that save need `packages: write`.

### Reusable workflows

A repository's `.github/workflows/*.yml` are thin callers that own the triggers and the concurrency; the jobs live here. The last column says whether the workflow does anything for an owner other than whuppi.

| Reusable workflow | What it does | Caller trigger | Other owners |
|---|---|---|---|
| `pr-checks.yml` | what the tree must hold: tracked files, changelog sanity, workflow and shell lint | a static job of the checks workflow, on every event | works |
| `pull-request.yml` | what the pull request says: commit title and authors, promotion chain, required checks against the branch's ruleset | `pull_request`, with `edited`, in a workflow with a gate of its own | works |
| `triage.yml` | auto-label and assign, revoke the `test-` labels | `issues`, `pull_request_target` | works, not in a fork |
| `auto-close.yml` | fix-released lifecycle: holds the label to a stable release, reminds, closes, reopens on `keep open` | `issues`, `issue_comment`, `schedule` | works |
| `labels.yml` | sync labels to whuppi/ci's `tool/labels.json` plus the repository's own labels.extra.json, in its `.github` folder | `push` (`labels.extra.json`), `workflow_dispatch` | works, not in a fork |
| `retry.yml` | re-runs a failed run's failed jobs once (a job that passed its `timeout-minutes` counts as failed), and jobs GitHub never gave a machine until its script's bound | `workflow_run` | works, not in a fork |
| `absorbed-failures.yml` | one issue that records every failure the retry absorbed, and a report of each job's limit beside its slowest successful run; the caller names the workflows in its required `workflows:` input, for example `Checks` | `schedule`, `workflow_dispatch` | works |
| `unattended-failures.yml` | one issue while the newest schedule or development-branch push run of a workflow is red; it closes when they are green; the caller names the workflows in its required `workflows:` input, for example `Checks` | `schedule`, `workflow_dispatch` | works |
| `upgrade-check.yml` | Flutter-SDK and lockfile refresh PRs | `schedule` | works |
| `release.yml` | release trigger, discover, publish to pub.dev | `push` (changelog) | works |
| `cache-cleanup.yml` | delete a closed PR's caches (keeps the quota for the default branch) | `pull_request` (closed) | works, not in a fork |
| `registry-cache-prune.yml` | delete old versions of the ghcr cache package (`registry-cache` retention) | `schedule`, `workflow_dispatch` | works, not in a fork |
| `mac-runner-selftest.yml` | prove the organization's own Mac runner: the pick, a job in a throwaway VM, its network limits (`mac-runner/README.md`) | `workflow_dispatch` | runs in this repository only |

**Auto-close (`auto-close.yml`).** `fix-released` says that a stable release carries the fix. The arm job takes the label off unless a comment by a maintainer or a bot names that release's version; a reporter's comment does not count, a prerelease does not count, and neither does a draft. A prerelease gets a comment only, never the label: that comment is posted from outside this repository. The window is two inputs, `days-before-reminder` (default 4) and `days-after-reminder` (default 3), seven days in all, and every notice states it. A reply whose line begins `keep open` reopens the issue if the sweep closed it, pulls the label and sets `kept-open`, which a maintainer clears by hand. A maintainer's own `keep open` is ignored.

### Tools

| Where | What it is |
|---|---|
| `tool/versions.env` | the version and sha256 pins of every binary a capability or a script downloads (fvm, the Dart SDK, Chrome, Firefox, geckodriver, Firefox for Android, the Android command-line tools, rustup-init and Rust, oras, bore, zizmor, actionlint, pinact); `tool/fetch_verified.sh` checks each before it runs |
| `tool/ci_tool.sh` | the one file of this repository's tools a package commits: it fetches the release the package's workflows pin into `.ci-tool/<ref>/` once, and runs the tool named by its path (`bash tool/ci_tool.sh tool/lint_shell.sh`) from there, locally and in CI alike |
| `tool/check_glibc_ceiling.sh` | fails a Linux library that asks for a newer glibc, libgcc or libstdc++ than the floor given (`bash tool/ci_tool.sh tool/check_glibc_ceiling.sh --glibc 2.28 <library>...`); the limits of each glibc are `tool/glibc_floors.tsv` |
| `tool/lint_shell.sh` | shellcheck, the portability scans and the rule that an early success states its reason (`# passes: <reason>`); a package runs it on its own scripts |
| `tool/commit-types.txt` | the commit types; a package's own file, when it keeps one, overrides it. The git hooks are installed by `tool/ci/install_hooks.sh` |
| `tool/ai-tools.txt` | the tools no commit may be authored by or name in a trailer (`tool/ci/check_commit_people.sh`, [`docs/COMMIT_PEOPLE.md`](docs/COMMIT_PEOPLE.md)); in a package's `tool/` folder, its own `commit-people-allow.txt` allows exact `Name <address>` pairs and its `commit-people.conf` switches the check off |
| `tool/secrets/secrets.sh` | the one secrets tool of a repository: it checks, sets, lists, uploads, materialises and compares the declared secrets between a vault and a CI store, through the adapters in `tool/secrets/vault/` and `tool/secrets/store/` (`docs/SECRETS.md`) |
| `mac-runner/` | runs the organization's macOS jobs in throwaway virtual machines on its own Mac (`mac-runner/README.md`) |

## How a version reaches a package

Releases are immutable version tags cut from `CHANGELOG.md`. Merging a pull request that adds a new top heading makes `self-release.yml` cut the tag, or `make release` does it locally. There is no moving major tag: it would change under every repository at once, untested. A repository pins an exact version everywhere and upgrades on its own: Dependabot opens one grouped pull request that bumps every `whuppi/ci` ref together, and that pull request runs the repository's own CI before it merges. An old pin keeps working.

`MAJOR` means a repository must change its caller stubs or its Makefile contract. `MINOR` is additive (a new capability, input or workflow). `PATCH` is fixes and pin bumps.

Pinning `@vX.Y.Z` is self-consistent: this repository's own internal refs are stamped to the same tag at release, so nothing resolves to another version. How the stamp works is in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md). Who owns and who bumps each pin is the table in [`docs/UPDATING.md`](docs/UPDATING.md).

## This repository

`main` plus version tags: there is no dev/prod promotion chain, since repositories pin tags and a promotion chain would guard nothing here.

`make check` runs the changelog shape check, the shell lint, the workflow and action YAML parse, actionlint and zizmor, the workflow and action rules, the support model's check and every offline test. It needs `shellcheck`, mikefarah's `yq` (or python3 with PyYAML for the YAML parse), `actionlint`, `pipx` and a Dart SDK, and fails naming the one that is missing. `make pins-check` sends a HEAD request to every pinned asset.

## Docs

| Doc | The question it answers |
|---|---|
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | Where does each thing live (local or CI-only, shared or specific), how do consumption, the file stamp and the ref stamp, and the release model fit together, and what is the setup of a new repository? |
| [`docs/UPDATING.md`](docs/UPDATING.md) | Who bumps which pin, how is a capability added, an interface changed, a release cut? |
| [`docs/CAPABILITY_ROADMAP.md`](docs/CAPABILITY_ROADMAP.md) | What is shared, what stays with the repository, what is planned? |
| [`mac-runner/README.md`](mac-runner/README.md) | How do I run macOS jobs on my own Mac? |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | How do I change this repository safely? |
| [`SECURITY.md`](SECURITY.md) | What is the supply-chain threat model? |
| [`docs/SUPPORT.md`](docs/SUPPORT.md) | What does this repository support, and how is each claim proven? |
