# whuppi/ci

Shared GitHub Actions for Flutter and Dart package repositories. You name a release tag, as with any action, and you upgrade when you choose.

Your `Makefile` is the boss: CI runs the make target that you run on your own machine, and nothing else decides what a check is.

| | You get |
|:---|:---|
| **Rows** | One JSON object names a make target and what its machine needs: a browser, an emulator, a cache. An action sets it up and runs it |
| **Reusable workflows** | Pull request checks, releases to pub.dev, upgrades, triage, retries, label sync |
| **A merge gate** | One required check per workflow, which fails by name when any job behind it did |
| **Verified tools** | Every binary that CI downloads is pinned by version and sha256, and checked before it runs |
| **macOS on your own Mac** | A controller that runs your organization's macOS jobs in throwaway virtual machines |

---

<details>
<summary><b>👀 Peek inside</b></summary>

- [Start](#start)
  - [1. Run a make target on a runner](#1-run-a-make-target-on-a-runner)
  - [2. Add the two workflows with a gate](#2-add-the-two-workflows-with-a-gate)
  - [3. Take the tools](#3-take-the-tools)
- [What a merge needs](#what-a-merge-needs)
- [What is in the box](#what-is-in-the-box)
  - [Actions](#actions)
  - [Capabilities](#capabilities)
  - [Reusable workflows](#reusable-workflows)
  - [Tools](#tools)
- [How a new version reaches you](#how-a-new-version-reaches-you)
- [Outside whuppi](#outside-whuppi)
- [Docs](#docs)

</details>

---

## Start

Replace `vX.Y.Z` everywhere with a release tag from the [releases page](https://github.com/whuppi/ci/releases). There is no moving major tag.

### 1. Run a make target on a runner

A job of your own workflow hands a row to `actions/row`. Its `runs-on` names a GitHub-hosted runner, or a runner of yours that is thrown away after the job and is started with `CI_THROWAWAY=true` (as [`mac-runner`](mac-runner/README.md) does): ci installs and deletes on the machine it runs on, and refuses any other.

```yaml
  test-web:
    runs-on: ubuntu-24.04
    timeout-minutes: 24
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/row@vX.Y.Z
        with:
          row: '{"make":"test-web","timeout_minutes":20,"chrome":true}'
```

- A row is a JSON object. `make` names the make target, and `timeout_minutes` is its limit in minutes.
- Every other key switches on a capability: here, a pinned Chrome. [Capabilities](#capabilities) lists them.
- A row without `timeout_minutes` is refused. Give the job's own `timeout-minutes`, the last guard, a few minutes more, so that the steps after a hung target can report it; a row the support tool writes carries that number as `job_timeout_minutes`.

<details>
<summary><b>🧰 a matrix of rows, and every rule of a row</b></summary>

<br>

A matrix job passes its row whole:

```yaml
    strategy:
      matrix:
        include:
          - name: Web Chrome
            runner: ubuntu-24.04
            make: test-web
            timeout_minutes: 20
            job_timeout_minutes: 24
            args: BROWSER=chrome
            chrome: true
          - name: Web Firefox
            runner: ubuntu-24.04
            make: test-web
            timeout_minutes: 20
            job_timeout_minutes: 24
            args: BROWSER=firefox
            firefox: true
    runs-on: ${{ matrix.runner }}
    timeout-minutes: ${{ matrix.job_timeout_minutes }}
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/row@vX.Y.Z
        with:
          row: ${{ toJSON(matrix) }}
```

| Rule | What it means |
|:---|:---|
| Known keys | `tool/row_keys.txt` lists every key and its default. A key that it does not list fails the step, unless you name it in `row-extra-keys` |
| Lists | A list in a row (vendor paths, cache paths, packages) is words with spaces between them. It splits at any whitespace, so an entry cannot hold a space |
| `row-overrides` | A JSON object whose keys win over the row's, for what only the run knows |
| What it can override | Caching only: `cache` |
| The time limit | `row-run` ends the make target at the row's limit, less what setup used, as a failed step that names it |

An override of what a row proves is refused on purpose: it would make the row's name and the support table untrue. This one builds from nothing on a schedule and replaces every cached archive:

```yaml
          row-overrides: >-
            {"cache":"${{ github.event_name == 'schedule' && 'write' || 'auto' }}"}
```

</details>

### 2. Add the two workflows with a gate

A package has two workflows whose last job is a gate. The gate is the one check that a branch requires.

| Workflow | It judges | It runs on `pull_request` types |
|:---|:---|:---|
| your checks workflow, with the rows | the tree | `opened, synchronize, reopened, ready_for_review, converted_to_draft`, and on a schedule and by hand |
| the pull request workflow | the pull request itself: its title, its commits' authors, its branches, the rules of its base branch | `opened, synchronize, reopened, edited, ready_for_review, converted_to_draft` |

A draft pull request runs no row: mark it "Ready for review" to start them. Until then its gates carry another name, so the required checks wait.

**The pull request workflow.** Every package has it, as it stands here:

```yaml
name: Pull request
on:
  pull_request:
    types: [opened, synchronize, reopened, edited, ready_for_review, converted_to_draft]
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
      actions: read  # the required-checks job reads the environments
    uses: whuppi/ci/.github/workflows/pull-request.yml@vX.Y.Z
  gate:
    name: "gate: Pull request${{ github.event.pull_request.draft && ', a draft: no row ran' || (github.base_ref && format(' into {0}', github.base_ref) || '') }}"
    needs: [pull-request]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    permissions:
      actions: read  # the gate lists the Actions caches of its ref
    steps:
      - uses: whuppi/ci/actions/gate@vX.Y.Z
        with:
          needs: ${{ toJSON(needs) }}
```

**The gate of your checks workflow.** It needs every other job of the workflow. With a plan it checks the repository out first, because it reads the plan table:

```yaml
  pull-request-checks:
    name: "static: Pull request checks"
    permissions:
      contents: read
    uses: whuppi/ci/.github/workflows/pr-checks.yml@vX.Y.Z
  gate:
    name: "gate: Checks${{ github.event.pull_request.draft && ', a draft: no row ran' || (github.base_ref && format(' into {0}', github.base_ref) || '') }}"
    # replace YOUR-JOBS with every other job of this workflow.
    # the support tool writes this list, between its gate-needs markers
    needs: [plan, pull-request-checks, YOUR-JOBS]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    permissions:
      contents: read
      actions: read  # the gate lists the Actions caches of its ref
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: whuppi/ci/actions/gate@vX.Y.Z
        with:
          needs: ${{ toJSON(needs) }}
          jobs: ${{ needs.plan.outputs.jobs }}
```

A checks workflow with no plan leaves out the checkout and `jobs`, as the pull request workflow does. Every needed job must then succeed.

Know these before you rely on a gate:

- **An edit starts the pull request workflow alone.** An edit of the title, the body or the base branch changes nothing that a row reads. Your checks workflow never runs on `edited`, `labeled` or `unlabeled`: GitHub reads only the newest run of a commit, so each of them would put another run in place of the real one.
- **A branch requires the gate names that end with its own name.** On a pull request into `dev` the gates are `gate: Checks into dev` and `gate: Pull request into dev`.
- Copy each gate's `name:` line exactly. The workflow lint knows that one form.
- **After a change of the base branch, push or reopen.** The pull request has no checks gate for the new branch, and waits. Push a commit, or close and reopen the pull request.

<details>
<summary><b>🧩 why does a gate's name carry the branch?</b></summary>

<br>

GitHub's required checks read the newest run of a workflow on a commit. A skipped job counts as passed. And one commit can be the head of pull requests into two branches.

So a gate that was judged for `dev` must not answer for `prod`, and a small run must never carry the name of the full one. The name says what the gate judged. On a schedule or a run by hand there is no base branch: the gate has its plain name, `gate: Checks`, which no ruleset requires.

The workflow lint refuses what breaks this:

- a gate on `pull_request` whose name does not end with the base branch
- a workflow with a gate that runs on `edited`, unless it is the caller of `pull-request.yml`
- a repository with a gate on `pull_request` and no caller of `pull-request.yml`

[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#what-a-gates-name-says) has the whole reasoning.

</details>

### 3. Take the tools

A package commits one file of this repository, `tool/ci_tool.sh`. It fetches the release that your workflows pin, once, and runs a tool from there, on your machine and in CI alike.

```sh
# once: copy tool/ci_tool.sh from a checkout of whuppi/ci at your tag
echo '.ci-tool/' >> .gitignore

# then call any tool by its path
bash tool/ci_tool.sh tool/lint_shell.sh
```

- Your Makefile names the tools that it calls.
- `pr-checks.yml` fails a pull request whose `tool/ci_tool.sh` differs from the release that you pin.
- With `sweepActions: true`, the pull request of `upgrade-check.yml` that moves the pin copies the new file too. Without it, copy the file yourself when you move the pin.

---

## What a merge needs

| | Production branch | Every other branch |
|:---|:---|:---|
| Required checks | its two gates: `gate: Checks into prod`, `gate: Pull request into prod` | its two gates, with its own name |
| Classes that a run takes | every class | the base and the portability rows |
| Merge method | a merge commit | a squash merge |

The checks are the same on every branch. The classes decide what a branch proves, never what it must pass ([why](docs/ARCHITECTURE.md#merge-rules)).

The rules live in repository rulesets, one for each branch, named `merge rules: <branch>`. An admin applies them once. Print them from a checkout of `whuppi/ci` at your tag, for your package's tree:

```sh
bash tool/ci/print_ruleset.sh /path/to/your/package dev prod |
  while read -r ruleset; do
    gh api --method POST repos/OWNER/REPO/rulesets --input - <<< "$ruleset"
  done
```

- **A branch with no rules fails** until its ruleset is applied.
- The rulesets also refuse a force push and a delete on every branch they name. The classic branch protection need not carry those.
- The branch names are inputs of `pull-request.yml`: `prod-branch` (default `prod`), `dev-branch` (default `dev`), `hotfix-prefix` (default `hotfix/`).
- The promotion chain reads all three, and `actions/plan` reads `prod-branch`.
- Who reviews, who is exempt and how a maintainer is added: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#merge-rules).

<details>
<summary><b>🧩 what does the Required checks job compare?</b></summary>

<br>

The `Required checks` job of `pull-request.yml` reads the active rules of the target branch, every page of them, and compares them with the names that the tree computes. It fails with one line for each mismatch:

| It finds | Why that is wrong |
|:---|:---|
| a required name with no job | the pull request waits forever |
| a computed name with no rule | nobody must pass it |
| a live environment that differs from `environments:` of `.github/reviews.yml`, or that the file does not state | a release waits for the people the file names ([Releases wait for a person](docs/ARCHITECTURE.md#releases-wait-for-a-person)) |
| a live review rule that differs from the one the tree prints | the review rule comes from your `.github/reviews.yml` (no file, no required review), the merge method from the branch |
| active rules without the force push rule (`non_fast_forward`) or the delete rule (`deletion`) | the branch is not protected |

A pull request's own token can read rulesets, which is why the rules live there. Who can bypass a ruleset is not compared: GitHub does not return it.

</details>

---

## What is in the box

### Actions

Call each as `whuppi/ci/actions/<name>@vX.Y.Z`.

| Action | What it does | Who calls it |
|:---|:---|:---|
| `actions/row` | takes a row, runs `row-setup`, then `row-run` | you |
| `actions/row-setup` | sets up every capability that the row names | you, when you need steps of your own before `row-run` |
| `actions/hardware` | says what the runner is, and holds a Mac against the label its row claims | `row-setup` |
| `actions/row-run` | runs the row's make target, on the direct, emulator or `linux-vm` path, then saves the caches | the same |
| `actions/plan` | decides what a run takes: which jobs, and which machine each runner label means | you; this repository's `checks.yml` |
| `actions/gate` | judges a gate job's needed jobs, and names each one that fails | your gate job |
| `actions/release-tool` | runs the shared `tool/ci/release.sh` from the action cache | you; `release.yml` |
| `actions/debug-ssh` | opens SSH into a runner through a Cloudflare quick tunnel, one for each job that uses it | you |
| `actions/upgrade-pr` | keeps one pull request per kind of automatic upgrade | an upgrade job |
| `actions/shared-pins` | raises the pins that every repository shares | only the reusable `upgrade-check.yml` |
| `actions/capabilities/<name>` | sets up one thing: a JDK, a browser, an emulator, a cache | `row-setup` and `row-run`; you can call one directly |

- When a row on a phone fails, `actions/row` keeps the phone's pictures, what an iPhone row left of each page and how it was lost, and the adb server's log of an Android row, as an artifact named after the row, for seven days. Your job needs no new permission for it.
- The artifact is `phone-screens-<name>` when the row's `name` is legal in an artifact's name. Otherwise the name is made legal, or the make target stands in for it, and a checksum of the row follows.
- If you call `row-setup` and `row-run` yourself, upload `test-results/` yourself.

<details>
<summary><b>🧰 what <code>actions/plan</code> puts out, and how <code>actions/gate</code> judges</b></summary>

<br>

**The outputs of `actions/plan`:**

| Output | What it is |
|:---|:---|
| `jobs` | a sorted JSON array: the job ids of the plan table that this run takes. Each generated rows job checks for its own id in its `if` |
| `runners` | a JSON object: each hosted runner label, and the machine it means in this run. That is the label itself, or your own Mac standing in for it |
| `unread` | `true` when every changed file is unread, so the run takes only the rows that keep the unread files |
| `release` | the version whose release the merge of this pull request starts; empty for any other run |
| `classes` | the row classes that this run takes. This repository's own `checks.yml` reads it |
| `own` | the hosted labels that a machine of your own stands in for, with spaces between them. Empty when there is none |

A job reads its machine as `fromJSON(needs.<plan job>.outputs.runners)[<label>]`.

**How `actions/gate` judges**, with `needs: ${{ toJSON(needs) }}`:

| A needed job | Must |
|:---|:---|
| that the plan lists | succeed. It can be skipped only when a job that it waits for did not succeed |
| that the plan does not list | be skipped |
| that is static | succeed |
| the plan itself | succeed, or the gate fails |
| of the ahead class, that failed or was cancelled | nothing: the gate prints a warning and does not fail for it |

With a plan, the gate also takes `jobs: ${{ needs.plan.outputs.jobs }}` and reads `tool/support.plan.json` from the workspace, so it runs after a checkout. Given no `jobs`, every needed job must succeed.

</details>

### Capabilities

A key in the row switches a capability on. `tool/row_keys.txt` lists every key and its default.

| Capability | Sets up |
|:---|:---|
| `android-emulator` | an Android emulator, API levels 21 to 37.0, and runs the script in it; a pinned Firefox for Android when the row asks for it |
| `chrome` | pinned Chrome and ChromeDriver, hash-verified |
| `firefox` | pinned Firefox and geckodriver, hash-verified |
| `safari` | Safari with remote automation on, macOS only |
| `ios-simulator` | an iOS simulator, on a runtime that you name |
| `headless-display` | a virtual display on Linux |
| `hw-accel` | hardware acceleration for emulators (KVM on Linux) |
| `linux-vm` | an old Linux (Ubuntu 20.04) under KVM, to run a row in |
| `linux-packages` | Ubuntu packages that a job needs |
| `free-disk-space` | disk on a Linux runner that a large build needs |
| `fat-volume` | a FAT32 or exFAT volume that the run can write to |
| `fvm` | the pinned FVM tool and the Flutter SDK of `.fvmrc` |
| `java` | a JDK for Android builds |
| `rust` | the pinned Rust toolchain, and a cache of the outside crates |
| `gradle-cache` | a cache of Gradle downloads |
| `registry-cache` | the one cache store, a package in the GitHub Container Registry |

Each lives in `actions/capabilities/<name>`.

On a phone, the Android emulator or the iPhone simulator:

- A page that loads and is not drawn within a minute fails the row by name. Not drawn means that the page gets no steady animation frames.
- On Android, the screen is saved every 20 seconds while the row's command runs. A failed row keeps the newest four pictures.
- Firefox for Android opens without its welcome screen, with the storage `persist()` prompt answered, and with no limit on how long a page's script runs.
- **With its welcome screen skipped, Firefox on the row's throwaway phone may send Mozilla the usage data that it sends for any user.**
- Chrome on Android 13 or later is granted the notification permission before the page opens.

**Caches live in your repository's own package**, `ghcr.io/<owner>/<repo>/cache`, and never in the GitHub Actions cache. The row key `cache` sets every cache of a row:

| `cache` | What the row does |
|:---|:---|
| `auto` (default) | `save` on a protected branch, `read` anywhere else |
| `off` | restores nothing and saves nothing: use it on the rows of a release |
| `read` | restores |
| `save` | restores, then saves |
| `write` | restores nothing, then saves: a build from nothing that replaces the archives |

- Only a run on a protected branch saves, and its job needs `packages: write`. A pull request reads, with no permission at all.
- The first save makes the package, which starts private. Set it to Public once, in its settings: no API does this. Until then nothing is saved, and a warning links the page.
- A private repository caches nothing.
- A cache never fails a row: a restore that goes wrong is a miss with a warning.
- Call `registry-cache-prune.yml` each day, or old archives stay for ever.

### Reusable workflows

Your `.github/workflows/*.yml` are thin callers: they own the triggers and the `concurrency` group, and grant the permissions of the jobs they call. The jobs live here.

| Workflow | What it does | You call it on |
|:---|:---|:---|
| `pr-checks.yml` | the jobs that read the tree: tracked files, changelog versions, workflow and shell lint | every event of your checks workflow |
| `pull-request.yml` | the jobs that read the pull request: its title and its commits' authors, the promotion chain, the required checks against the base branch's ruleset | `pull_request` |
| `release.yml` | release trigger, your `make archive` on the stamped tree, and, after one approval of the branch's environment, the tag and the upload of that archive to pub.dev | `push` (changelog), `workflow_dispatch` |
| `upgrade-check.yml` | one pull request per kind: the Flutter SDK pin, the lockfiles and, when you opt in, the pins of `tool/versions.env` and every action ref | `schedule` |
| `triage.yml` | labels and assigns, and takes the `test-` labels off | `issues`, `pull_request_target` |
| `labels.yml` | syncs labels to `tool/labels.json` plus your own `labels.extra.json`, in your `.github` folder | `push` (`labels.extra.json`), `workflow_dispatch` |
| `auto-close.yml` | holds the `fix-released` label to a stable release, reminds, closes, reopens on `keep open` | `issues`, `issue_comment`, `schedule` |
| `retry.yml` | runs a failed run's failed jobs again, one time | `workflow_run` |
| `absorbed-failures.yml` | one issue that records every failure that the retry absorbed | `schedule`, `workflow_dispatch` |
| `unattended-failures.yml` | one issue while the newest scheduled or development-branch run of a workflow is red | `schedule`, `workflow_dispatch` |
| `registry-cache-prune.yml` | deletes old versions of the `registry-cache` package | `schedule`, `workflow_dispatch` |

- `pr-checks.yml` takes `runner`, `changelog-check` and `shell-lint`. `pull-request.yml` takes `runner` and the three branch inputs.
- `absorbed-failures.yml` and `unattended-failures.yml` need the input `workflows:`, the names of the workflows to watch, for example `Checks`.
- `retry.yml` counts a job that passed its `timeout-minutes` as failed. It also runs again a job that GitHub never gave a machine, up to its script's bound.
- `absorbed-failures.yml` also reports each job's limit beside its slowest successful run. `unattended-failures.yml` closes its issue when the runs are green.

<details>
<summary><b>🧰 how <code>auto-close.yml</code> decides</b></summary>

<br>

`fix-released` says that a stable release carries the fix.

| What happens | What the workflow does |
|:---|:---|
| the label is set, and no comment by a maintainer or a bot names that release's version | takes the label off. A reporter's comment, a prerelease and a draft do not count |
| a prerelease carries the fix | a comment only, never the label. That comment is posted from outside this repository |
| the label stays | reminds after `days-before-reminder` idle days (default 4), closes `days-after-reminder` days later (default 3). Any comment starts the count again |
| a reply whose line begins `keep open` | reopens the issue if the sweep closed it, takes the label off and sets `kept-open`, which a maintainer clears by hand |
| a maintainer's own `keep open` | nothing |

</details>

### Tools

Run each through `bash tool/ci_tool.sh <path>`.

| Tool | What it is |
|:---|:---|
| `tool/ci_tool.sh` | the one file that a package commits: it fetches the pinned release into `.ci-tool/<ref>/` once and runs a tool from there |
| `tool/lint_shell.sh` | shellcheck, the portability scans, and the rule that an early success states its reason (`# passes: <reason>`). Run it on your own scripts |
| `tool/check_archive.sh` | lets pub write the archive it would upload, and holds its files and its size to `tool/archive.tsv` ([add it](docs/UPDATING.md#moving-to-1700)) |
| `tool/check_glibc_ceiling.sh` | fails a Linux library that asks for a newer glibc, libgcc or libstdc++ than the floor you give. `tool/glibc_floors.tsv` has each glibc's limits |
| `tool/support_matrix/support.sh` | the support model. You write `tool/support.yaml`, and `support.sh check` holds you to it. Its folder's README has a complete small model |
| `tool/doc_samples/doc_samples.sh` | holds the Dart samples of your documents equal to code under `test/doc_samples/` that is proven ([add a sample](tool/doc_samples/README.md), [adopt it](docs/UPDATING.md#adopting-the-doc-samples-tool)) |
| `tool/secrets/secrets.sh` | checks, sets, lists, uploads, materialises and compares the declared secrets between a vault and a CI store ([`docs/SECRETS.md`](docs/SECRETS.md)) |
| `tool/versions.env` | the version and the sha256 of every binary that a capability or a script downloads. `tool/fetch_verified.sh` checks each before it runs |
| `tool/commit-types.txt` | the commit types. Your own file, when you keep one, overrides it. `tool/ci/install_hooks.sh` installs the git hooks |
| `tool/ai-tools.txt` | the tools that no commit may be authored by, or name in a trailer ([`docs/COMMIT_PEOPLE.md`](docs/COMMIT_PEOPLE.md)) |
| `mac-runner/` | runs your organization's macOS jobs in throwaway virtual machines on its own Mac ([`mac-runner/README.md`](mac-runner/README.md)) |

```sh
bash tool/ci_tool.sh tool/check_glibc_ceiling.sh --glibc 2.28 <library>...
bash tool/ci_tool.sh tool/support_matrix/support.sh check
bash tool/ci_tool.sh tool/doc_samples/doc_samples.sh check
```

- The pinned binaries are fvm, the Dart SDK, Chrome, Firefox, geckodriver, Firefox for Android, the Android command-line tools, rustup-init and Rust, oras, cloudflared, zizmor, actionlint and pinact.
- For the commit-people check, in a package's `tool/` folder, its own `commit-people-allow.txt` allows exact `Name <address>` pairs, and its `commit-people.conf` switches the check off.

---

## How a new version reaches you

A tag never moves under you. You pin an exact version everywhere, and you upgrade on your own day.

- A release is an immutable version tag, cut from `CHANGELOG.md`.
- There is no moving major tag. It would change under every repository at once, untested.
- Dependabot opens one grouped pull request that raises the `whuppi/ci` refs of your workflows. That pull request runs your own CI before it merges.
- Dependabot never reads a `uses:` inside a composite action. If you have one, call `upgrade-check.yml` with `sweepActions: true`: one job then owns every action ref.
- An old pin keeps working.

| A change in | Means |
|:---|:---|
| `MAJOR` | you must change your caller workflows or your Makefile's contract |
| `MINOR` | something new: a capability, an input, a workflow |
| `PATCH` | fixes and raised pins |

A pin of `@vX.Y.Z` is consistent with itself: this repository's own internal references are stamped to the same tag at release, so nothing resolves to another version. [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) says how the stamp works. [`docs/UPDATING.md`](docs/UPDATING.md) has the table of who owns and who raises each pin.

---

## Outside whuppi

whuppi wrote this for its own packages and publishes it as it is. What is promised: you use whuppi/ci from your own repositories at a release tag, with nothing of whuppi's in the way.

| Part | For a repository of another owner |
|:---|:---|
| every action and every capability | works. Nothing in them checks the owner |
| `pr-checks.yml`, `pull-request.yml`, `release.yml`, `upgrade-check.yml`, `auto-close.yml`, `absorbed-failures.yml`, `unattended-failures.yml` | work. Some check out `whuppi/ci` at the tag that you pin |
| `triage.yml`, `labels.yml`, `retry.yml`, `registry-cache-prune.yml` | work, and no job runs in a fork |
| `tool/ci_tool.sh` and the tools | work |
| `mac-runner/` | works for an organization that you own: `--org` is required ([`mac-runner/README.md`](mac-runner/README.md)) |
| `mac-runner-selftest.yml`, and this repository's own release and upgrade | run in `whuppi/ci` only |

What you bring:

| You need | Details |
|:---|:---|
| The secret `pub-credentials` | for `release.yml`: the pub.dev credential |
| The secret `CI_ACTIONS_TOKEN` | only for `upgrade-check.yml` called with `sweepActions: true`. Everything else runs on `GITHUB_TOKEN` |
| Organization variables | only for an organization with a Mac of its own: `OWN_RUNNER_AUTHORS`, the JSON list of the logins whose pull requests it may run. The Mac controller writes its own `OWN_RUNNER_<NAME>`, and `actions/plan` reads them |
| Labels | `labels.yml` syncs every label of `tool/labels.json` |
| People | `triage.yml` assigns no one unless you pass `assignee`. `auto-close.yml` mentions no one unless you pass `maintainers-mention` |

Without those variables, a run behaves as if there were no Mac controller.

The labels that the automations act on:

- on a pull request: `test-base`, `test-pairwise`, `test-ahead`, `test-sample`, `test-all`, and `hosted-runners` for one that uses no own machine. No label starts a run: a test label counts from the next run on, and for the commit that stands you press "Re-run all jobs", or run `gh run rerun <id>`, once its run has ended
- for auto-close: `fix-released` and `kept-open`

A fork of this repository is not promised a release of its own: the internal references say `whuppi/ci` on purpose, because the tag is the unit of compatibility. [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#this-repository-once) says what a fork changes.

---

## Docs

| You want to | Read |
|:---|:---|
| know where each thing lives, how the release model fits together, and how a new repository is set up | [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) |
| know who raises which pin, and how a capability is added or a release cut | [`docs/UPDATING.md`](docs/UPDATING.md) |
| know what is shared, what stays with your repository, and what is planned | [`docs/CAPABILITY_ROADMAP.md`](docs/CAPABILITY_ROADMAP.md) |
| know what this repository supports, and how each claim is proven | [`docs/SUPPORT.md`](docs/SUPPORT.md) |
| run macOS jobs on your own Mac | [`mac-runner/README.md`](mac-runner/README.md) |
| read the supply-chain threat model | [`SECURITY.md`](SECURITY.md) |
| change this repository | [`CONTRIBUTING.md`](CONTRIBUTING.md) |
