# whuppi/ci — Architecture

How the shared CI is put together. For the consumer-facing surface see the
README.

## Where each thing lives — the map

Everything in a consumer repo answers to one question, and the answer forces
both where it sits and how it's shared:

> **Does a human run this locally, or does only CI run it?**

```
                 RUN LOCALLY (via make)          CI-ONLY
                 ──────────────────────          ─────────────────────
 SHARED          stamped .sh                     referenced @v
 (whuppi/ci       analyze_core, lint_shell,       reusable workflows,
  is the truth)   platforms_gate                  make-target, capabilities,
                  copied into each repo →          release-tool, matrix-filter
                  CAN drift; needs a guard         uses: whuppi/ci/…@v; can't drift

 SPECIFIC        owned tool/*.sh + Makefile       owned .github/workflows +
 (the repo        the build, tests, fixtures      tool/ci/*.sh (release_hooks,
  is the truth)                                    the upgrade job, reconcilers)
```

- **CI-only + shared → reference `@v`.** GitHub delivers it; nothing is copied,
  so it can't drift. This is most of whuppi/ci and where it earns its keep
  (elaborated in *Two consumption mechanisms* and *The release surface*).
- **Local + shared → stamp.** A `make` target can't call a reusable workflow, so
  a locally-runnable shared gate has to be a real file in the repo, copied from
  the canonical one here. The ONE quadrant that can drift.
- **Specific → own it** (enumerated in *What stays consumer-side*).

The naming boundary is load-bearing:
- **`tool/`** holds what a consumer gets as a file stamp or runs through make:
  the stamped gates and helpers, `versions.env`, `fetch_verified.sh`.
- **`tool/ci/`** holds this repository's own scripts (release_hooks, the upgrade
  job, the emulator reconciler, the action rules, the shared library
  `lib.sh`), which a make target or an action may call. A consumer never gets one
  as a file stamp.

Discipline for the stamp quadrant — the file stamp, the only drift-prone one
(the workspace stampers copy the files of `tool/stamped-files.txt`, the git
hooks and commit-types into each repo; a file stamp, distinct from the ref stamp
of *The versioned-release model*):
- The canonical copy lives here; the stamped copy in a consumer is never authored
  there — it carries a do-not-edit header naming the canonical and the re-stamp rule.
- One workspace stamper is the single writer; a consistency guard fails a PR
  whose whuppi/ci refs or stamped copies have drifted.
- Prefer reference over stamp: stamp only when it MUST run locally. If it's
  CI-only, make it a workflow or action and reference `@v`.

Two stamped tools are not gates of the source. They are helpers of a browser
row: `tool/web_report_check.dart` fails a row whose suites ran in another
browser or in which no test passed, and `tool/web_driver.sh` starts the
WebDriver server of a browser, runs a command and stops the server. They are
stamped because the consumer's Makefile calls them, locally and in CI alike.

Four more folders have a place of their own:
- `tool/support_matrix/` is the support tool, a Dart package that computes a package's
  support model; it is file-stamped to consumers (list in `tool/stamped-files.txt`).
- `tool/debug-ssh/connect.sh` logs in to a runner that `actions/debug-ssh` opened;
  a person runs it, and it is not stamped.
- `deploy/` holds `.deploy/secrets.sh`, the workspace's secrets convention for
  this repository's own release environment and organization secrets.
- `mac-runner/` is the controller of the organization's own Mac runner, a Python
  program with its own README; `resolve-runners` and `mac-runner-selftest.yml`
  use it.

### Stamped files stay stamped, hardened

The stamped local gates (`analyze_core`, `lint_shell`, `platforms_gate` and the
rest of `tool/stamped-files.txt`) are identical across consumers, so one
canonical source guarded against drift beats a copy per repository that
diverges silently. The guard:
- every stamped file carries a do-not-edit header naming the canonical and the
  re-stamp rule;
- `tool/stamped-files.txt` is the manifest of what is stamped: the workspace
  stamper and the drift guard both read it, so neither can disagree about the
  set;
- the shared pr-checks lint fails any consumer PR whose stamped copy differs
  from the whuppi/ci canonical it pins.

## Two consumption mechanisms

**Reusable workflows** (`workflow_call`). A consumer's workflow file is a thin
caller: it owns the `on:` triggers, the `concurrency` group, and any
privileged-trigger `zizmor: ignore` comment; it calls a workflow here with
`uses: whuppi/ci/.github/workflows/<name>.yml@vX.Y.Z`. The callee owns the jobs.
A caller job must grant the union of the callee jobs' permissions. Callees take
a `runner` string input rather than a `workflow_dispatch` choice menu — the menu
belongs caller-side.

**Composite actions**. A consumer's own workflows (its fast-gate `ci.yml`, its
cross-target `full-test.yml`) call `whuppi/ci/actions/make-target@vX.Y.Z`, which
sets up capabilities and runs a Makefile target. The Makefile is the single
source of truth for what CI runs, so the same command runs locally and in CI.

## Script access — two paths, never crossed

A composite action reads its own repo's files through `GITHUB_ACTION_PATH` (the
runner materializes the whole action repo under `_actions/…`, separate from any
consumer checkout). Depth from an action file to the repo root:

| Action file | Repo root |
|---|---|
| `actions/capabilities/<x>/action.yml` | `$GITHUB_ACTION_PATH/../../..` |
| `actions/debug-ssh/action.yml`, `actions/release-tool/action.yml` | `$GITHUB_ACTION_PATH/../..` |

Each such `run:` block sets a `CI_ROOT` from that depth and sources
`"$CI_ROOT/tool/versions.env"` / calls the tool scripts through it.
`setup` and `run` sit one level higher, so their root is `$GITHUB_ACTION_PATH/../..`: both read `tool/row_keys.txt` through `tool/ci/resolve_row.sh`. `make-target`'s YAML reads no repo file.

For running the shared release.sh, prefer the `release-tool` action over a
workspace checkout, in every workflow — reusable AND consumer-authored. It runs
the script from the action cache in the consumer's working directory, so (a)
its ref is Dependabot-bumpable like any action (a checkout step's `with: ref:`
is NOT), and (b) nothing shared sits in the workspace to leak into a stamped
release tree or pub tarball. The remaining `.whuppi-ci/` checkout pattern is
for reusable-workflow jobs that need MULTIPLE tool files at once (pr-checks'
workflow-lint: versions.env + lint_shell + the commit-types fallback); as
defense-in-depth, release.sh's discover excludes `.whuppi-ci` from the stamped
tree even though nothing should put it there anymore.

## make-target — the orchestration contract

`make-target` is two actions and nothing else: `setup` (every capability that
sets up) then `run` (the make target on its direct or emulator path, and
the cache saves). A package whose toolchain this repository does not know
calls `setup`, its own steps, then `run`, and needs no copy of anything.
When `setup` fails, `run` is skipped whole, its cache save included.

A workflow hands over a row whole: `row: ${{ toJSON(matrix) }}`. The
first step of `setup` and of `run` is `tool/ci/resolve_row.sh`, which gives
every later step its value: the row's key when the row has it, else the input
of the same name. `tool/row_keys.txt` lists the keys; a key it does not list
fails the step, unless the caller names it in `row-extra-keys`. A test holds
that list equal to the `steps.row.outputs` that `setup` and `run` read. A new capability is therefore one
key in that file and no edit in any consumer's workflow.

What `setup` learns and the make target needs travels in one file,
`$RUNNER_TEMP/run-env.sh`: `setup` writes it (the Rust capability's cargo
settings, `FAT_VOLUME`) and outputs its path as `env-file`, and `run` sources
it before it calls make. Nothing computed is written to `GITHUB_ENV`, so a
step of the caller between the two does not see these values.

A capability's logic is a script beside its `action.yml` (`install_firefox.sh`,
`boot_vm.sh`, `make_volume.sh`), with a test that runs offline on stubs and fakes;
the YAML passes inputs and writes the fixed lines that only YAML may write. A
script that does one thing is named `<verb>_<object>.sh`; a script with phases is
`<object>.sh <phase>`; no two scripts share a name. A script finds the
repository root, runs a write as root and hands results back through
`tool/ci/capability_lib.sh` (`ci_root`, `as_root`, `write_result`): a result is
a `key=value` line appended to the file `RESULT_FILE` names, which the YAML sets
to `GITHUB_OUTPUT`. A script reaches a step as `INPUTS_<NAME>` for an input and
`ROW_<NAME>` for a row value; an override for the offline test is
`<CAPABILITY>_<WHAT>`; a fault is `::error::<capability>: <message>` on stderr. Such a
script runs on a developer's machine and inside `capabilities/linux-vm`'s
guest, where no action runs.

A row with `linux-vm` runs on a third path beside the direct one and the
emulator one: `setup` refuses the keys that cannot work in the machine
(`linux-vm/check_row_for_vm.sh`), boots it after `fvm`, and `run` hands the same
run script to `linux-vm/run_row_in_vm.sh`, which copies the SDK and the package
into the guest at the paths they have on the runner and runs the script
there. The machine is stopped when the run ends, also after a failure.

Inside `actions/`, every ref to this repository says `@main`, so a pull
request here would test `main`'s copy of a nested action. `self-check.yml`
therefore checks the repository out a second time, turns those refs into
local paths with `tool/ci/local_refs.sh`, and runs a fixture package's row
through that copy of `make-target`.

Capabilities are independent actions under `actions/capabilities/`, each
setting up one thing (a JDK, a pinned Chrome, an emulator). `make-target` is a
flat list of `if:`-gated capability calls with zero logic of its own. The run
command is authored ONCE into `/tmp/make-run.sh` — `flutter doctor -v` then
`make <target>` — and both the direct path and the emulator path execute that
same file, so the two can never drift. Doctor always runs against the fully
set-up environment (live emulator on Android, host elsewhere) on the line
before make.

The Android emulator carries a teardown watchdog: on CPU-starved CI emulators
Flutter's teardown hangs (adb force-stop on Binder IPC; fire-and-forget DDS
shutdown), so the watchdog kills the stuck teardown and a reconciler
(`tool/ci/reconcile_test_json.sh`) decides pass/fail from the machine JSON
report plus the captured console, not the killed process's exit code. The report
path is an input (`report-json`, default `test-results/int-android.json`) the
consumer's make target must write to.

An iOS simulator row carries a launch watchdog (`ios-simulator/launch_watchdog.sh`,
named by the capability's output and applied by `make-target` as a prefix to the run).
Flutter's tool learns the VM service's address from one line of the simulator's
live log and waits for it with no limit; when the app prints that line before
the log stream has attached, the tool stays at "Waiting for VM Service port to be
available..." until the job's limit. When that line stays the last output for
`IOS_LAUNCH_BOUND` seconds (default 120), the watchdog ends the run and the app
in the simulator, says so in the log, and starts the target again, up to
`IOS_LAUNCH_RESTARTS` times (default 2). It reads a trace line, so the target
must run Flutter with `-v` on CI. A run that ends by itself, with any exit code,
is never started again, so a real failure is never retried. The race is
[flutter/flutter#181771](https://github.com/flutter/flutter/issues/181771), fixed
in the tool from Flutter 3.51 on; the watchdog goes when no consumer pins an
older Flutter.

A full-test row gates itself with the `matrix-filter` action (portability
toggle + name filter → a `match` output every later step checks), so a skipped
row completes green without setting up anything.

## The versioned-release model + the ref stamp

whuppi/ci ships immutable version tags cut from `CHANGELOG.md`. Consumers pin
exact versions and upgrade one repo at a time through a grouped Dependabot PR
that runs that consumer's own CI. This is the whole reason for versioned
releases: a shared-CI change lands in each consumer on its own schedule, tested
by the PR that adopts it, never all at once.

The subtlety this creates is internal self-consistency. whuppi/ci's own cross-
references — make-target → its capabilities, a reusable workflow → its
`.whuppi-ci` checkout — must resolve to the SAME version the consumer pinned. On
`main` every internal ref says `@main` (and `ref: main`), so the repo is
self-consistent for anyone consuming `@main` and for its own PR checks. At
release time, `self-release.yml` (or `make release` locally) runs the shared
`tool/ci/release.sh --discover`, whose `release_stamp_tree` hook (in
`tool/ci/release_hooks.sh`) rewrites every `@main` → `@vX.Y.Z` and every
`whuppi/ci` checkout's `ref: main` → `ref: vX.Y.Z` in a detached commit, tags
that commit, and creates the release. The recipe to cut one is in
[`UPDATING.md`](UPDATING.md).
`main` never carries the ref stamp. `self-check.yml`'s `internal-refs-are-main` job
fails any PR that hand-writes a version tag into an internal ref, so a stamped
ref can't leak back onto `main` and freeze internals at an old release.

Because these first-party refs are `@main`/`@vX.Y.Z` rather than SHA-pinned,
zizmor's blanket `unpinned-uses` policy would reject them. `.github/zizmor.yml`
sets a `ref-pin` policy for `whuppi/ci/*` only — the tag/branch ref is the pin,
and the ref stamp makes it exact at release. Every third-party action still
requires a SHA. Consumers carry the same one-line config so their own
`@vX.Y.Z` pins pass the same gate.

## How this repository proves itself

It uses what it gives a package. `tool/support.yaml` is its own support file:
each capability's check, the systems the check runs on, and the rows that run
it. `tool/support_matrix` writes three lists of `self-check.yml` from it (the path
sets, the quick list and the rows) and `docs/SUPPORT.md`; `make support` fails
when one of them was edited by hand.

A check is a script beside its capability and a make target, so a developer
runs `make check-firefox` on a machine that has Firefox. On a runner a row runs
through this repository's own `make-target`, in a small package beside the
checkout (`tool/ci/self_package.sh`): `make-target` sets the machine up from the
row's keys, then runs the check, the way a package's row runs a test.

| When | What runs |
|---|---|
| every push of a pull request | the static checks, and each check whose paths the push touched, once, on Linux |
| a pull request with the label `test-full`, the weekly run, a manual run | every row, on every system |
| the first of each month, or a pull request with `test-pair-wise` | also every Android level and every iOS runtime |

A capability whose check needs a step's output stays a job written by hand,
with one script or `make` call to a step. Rule 1 of `tool/ci/lint_actions.sh`
holds the workflows `self-*.yml` to that, and rule 15 holds every job name to
the form `<kind>: <what>`.

## The repo guard

Privileged reusable workflows (triage, retry, labels) guard on
`github.repository_owner == 'whuppi'`, generalizing the reference package's
exact-repo guard. A fork that enables Actions can't run them in its own context;
every whuppi repo can.

## What stays consumer-side

Triggers, concurrency groups, test matrices, the Makefile, the `.github/`
manifests (`labels.json`, `labeler.yml`, `actionlint.yaml`, `CODEOWNERS`,
`dependabot.yml`, `zizmor.yml`), the Flutter SDK pin (`.fvmrc`), the two-lane
changelogs, and any genuinely package-specific machinery (a native build, its
pins, its `release_hooks.sh`). whuppi/ci owns the jobs and the shared supply
chain; the consumer owns what to run them on and what to run.

The git hooks (`.githooks/`) and `tool/commit-types.txt` sit in each consumer
for standalone-clone integrity but are NOT hand-maintained there — the
canonical copies live in this repo (`hooks/`, `tool/commit-types.txt`) and the
workspace's `stamp-hooks.sh` re-stamps every consumer when they change.

## The release surface

One engine — `tool/ci/release.sh` — releases every repo: consumers run it via
the release-tool action, and this repo runs it directly. It's changelog-driven —
a two-lane (`CHANGELOG.md` + `CHANGELOG.pre.md`) model for packages, single-lane
(`CHANGELOG.md` on `main`) for this repo. It gates on "one new version at the
top; every heading below is tagged", discovers the version, stamps a tag commit,
and creates the release. A release starts when a push adds a version heading;
a heading that carries the line `<!-- release: hold -->` starts none, and takes
bullets over as many pull requests as the work needs, until a push removes the
line. Per-repo tree edits at stamp time are the
`release_stamp_tree` hook in each repo's `tool/ci/release_hooks.sh` (this repo:
the internal-ref freeze; pdf_manipulator: extra asset hashes). The mode
tables live in each script's header — read those, not a copy here.

## First-push runbook

The one-time sequence when this repo goes to GitHub:

1. Create `whuppi/ci` → push `main` → add the `RELEASE_TOKEN` secret to the
   `release` environment (a fine-grained PAT for this repo, Contents +
   Workflows RW; store it via `deploy/.deploy/secrets.sh set
   release/RELEASE_TOKEN <pat>`). Then dispatch `self-release.yml` (or run
   `make release` locally) to cut `v1.0.0` from the seeded changelog heading,
   as `UPDATING.md` says.
2. Org Actions access: if the repo is private, Settings → Actions → Access →
   "Accessible from repositories in the whuppi organization" (public needs
   nothing).
3. Per consumer: create dev/prod GitHub environments (prod with required
   reviewers) + the `PUB_CREDENTIALS` secret per environment; apply the
   repo-setup branch protection with the new required checks (`CI Gate`,
   `Full Test Gate`, the pr-checks job names); run the labels workflow once
   via dispatch.
4. Slopfairy (the shared AI review bot — part of CI/CD, easy to miss because it
   lives outside the repo's own files): add the repo to the `slopfairy-bot` org
   team with push
   (`gh api orgs/whuppi/teams/slopfairy-bot/repos/whuppi/<repo> -X PUT -f permission=push`),
   install the `slopfairy-prod` GitHub App on the repo (org **Settings → GitHub
   Apps → slopfairy-prod → Configure →** add it — the REST install endpoint is
   org-owner-only, so this is a web step), and add `.github/slopfairy.yml` (copy
   device_io's for a pure package, pdf_manipulator's for a native one). Without
   the team + app she can't see the repo's PRs at all.

Steady-state upgrade flow: merge a changelog PR here → `self-release.yml`
cuts `vX.Y.Z` → each consumer's Dependabot opens ONE grouped PR bumping every
whuppi/ci pin → that PR's fast gate runs automatically; add `test-full`
for the full matrix when the release touches test-path behavior → merge when
green. Consumers upgrade independently; old pins work forever.
