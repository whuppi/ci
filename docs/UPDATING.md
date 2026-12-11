# Updating whuppi/ci

Maintenance recipes. For how the pieces fit together see
[`ARCHITECTURE.md`](ARCHITECTURE.md) — its first-push runbook covers
consumer onboarding.

---

## Who bumps what (the ownership table)

| Thing | Bumped by | You do |
|---|---|---|
| Tool/binary pins (`tool/versions.env`, the Dart SDK of the self-check included) | `self-upgrade.yml` daily PR | Review the hashes, merge, cut a release |
| The Ubuntu 20.04 cloud image of `capabilities/linux-vm` (+ sha256, in `tool/versions.env`) | by hand, a decision: 20.04 has left standard support and nothing newer is published; the upgrade job only checks each day that the file can still be downloaded | Nothing, unless the file is gone |
| Consumer **pub deps** (every package folder) | consumer's **Dependabot** (pub ecosystem only, one entry per folder) | Review + merge its grouped PRs |
| **Every action `uses:` ref** — whuppi/ci + third-party, workflows AND composites | the `action-refs` job in the reusable `upgrade-check.yml` (opt-in) | Review + merge the one bump PR it opens |
| Consumers' Flutter SDK + lockfiles | reusable `upgrade-check.yml`: the flutter-sdk job bumps every `.fvmrc` in the repo (each app folder carries its own), the lockfiles job refreshes every committed `pubspec.lock` outside `vendor/` | Nothing here |

**One owner for every action ref (`action-refs`).** Dependabot's github-actions
updater never reads `uses:` refs inside composite `action.yml`
([dependabot/dependabot-core#6704](https://github.com/dependabot/dependabot-core/issues/6704),
open) — a consumer's vendored `make-target/action.yml`, and any third-party action
pinned inside a composite, is invisible to it. Splitting action updates between
Dependabot (workflows) and a sweep (composites) is a half-and-half we refuse: it
also splits the whuppi/ci pin, which the `pin-availability` gate rejects. So the
opt-in `action-refs` job owns **all** of it — every `uses:` ref in `.github`,
workflow and composite alike: it sweeps every whuppi/ci ref to the latest release
(uniform by construction) and pins every third-party action to the latest SHA with
`pinact` (which reads composites). Dependabot is left owning **only pub deps** —
the one thing nothing else here covers. A consumer opts in by calling the reusable
with `sweepActions: true`, passing `CI_ACTIONS_TOKEN`, and dropping the whole
`github-actions` ecosystem from its Dependabot config. The token is a whuppi org
secret (`CI_ACTIONS_TOKEN`, a Workflows-scope PAT) — the sweep writes
`.github/workflows/`, which `GITHUB_TOKEN` can't.

A pin bump merged to `main` reaches nobody until a release is cut — merging
and releasing are separate, deliberate steps.

## Adding a capability

1. New folder `actions/capabilities/<name>/`. The logic is a script there
   (`install_<tool>.sh`, or a verb and an object that say what it does) with a test beside it
   that runs offline on stubs and fakes; `action.yml` passes the inputs and calls
   the script. `capabilities/firefox` is the pattern. If it downloads a
   binary: pin the version and the sha256 of each platform in
   `tool/versions.env`, fetch through `tool/fetch_verified.sh`, and add a
   bump block and `asset_urls` entries to `tool/ci/upgrade.sh` so the daily
   upgrade job owns it.
2. Wire it into `actions/setup/action.yml`: an `if:`-gated call using `@main`
   (never a version tag) that reads `steps.row.outputs.<key>`, and the key, with
   its default, in `tool/row_keys.txt`. `tool/ci/resolve_row_test.sh` fails when
   the keys of the file and the outputs `setup` and `run` read differ.
3. Give it a check: `actions/capabilities/<name>/check_<name>.sh` with its
   test, which asks a machine that has the capability whether it is there as
   promised (`check_firefox.sh` is the pattern). `make check-<name>` runs it.
   Then name the check in `tool/support.yaml`, with its row key, its path set
   and a row for each system it serves, and run `make support-write`: the rows
   of `self-check.yml` and `docs/SUPPORT.md` are written from that file, never
   by hand. A capability whose check needs a step's output cannot be a row; it
   gets a job in `self-check.yml` whose steps are one script or `make` call
   each, named `capability: <what> (<system>)`. `make test-tools` finds the
   tests by their names, and `tool/ci/lint_actions.sh` says what the folder
   still lacks. Decide whether
   the key works inside `linux-vm`; when it does not, add it to the list in
   `actions/capabilities/linux-vm/check_row_for_vm.sh`.
4. `make check`, then a MINOR release. Consumers opt in by a key in a row —
   additive, nothing breaks.

## Changing make-target's or a reusable workflow's interface

Inputs, secrets, and job/step contracts ARE the compatibility surface.
Renaming/removing an input, changing a default that alters behavior, or
renaming a gate job consumers list in branch protection = **MAJOR** release +
a CHANGELOG entry spelling out what consumers must change. Adding an optional
input with a safe default = MINOR.

## Editing the shared release script

`tool/ci/release.sh` runs inside every consumer's release. Before merging a
behavior change, prove parity or intent on a real consumer checkout:

```bash
cd ../<consumer> && export GITHUB_REPOSITORY=whuppi/<consumer>
BRANCH=dev  bash ../ci/tool/ci/release.sh --check-versions
BRANCH=prod bash ../ci/tool/ci/release.sh --check-versions
```

Consumer-specific asset hashing belongs in THEIR `tool/ci/release_hooks.sh`
(`release_extra_asset_hashes` → `name<TAB>sha256` lines), never in the shared
script.

## Editing the hooks or commit-types

`hooks/commit-msg`, `hooks/pre-commit`, and `tool/commit-types.txt` here are
the canonical copies. After editing:

```bash
/Users/deepanshu/personal1/whuppi/.claude/scripts/stamp-hooks.sh --apply
```

then commit each consumer's re-stamped files. Never edit a consumer's
`.githooks/` directly — the next stamp reverts it.

## Cutting a release

Prerequisite (one-time): a `RELEASE_TOKEN` secret on the `release` environment —
a fine-grained PAT scoped to THIS repo with **Contents + Workflows read/write**.
The stamp commit edits `.github/workflows/` files, and neither `GITHUB_TOKEN`
nor a GitHub App token can carry the `workflows` scope, so a token that has it
is required. Stored via the deploy tooling:
`deploy/.deploy/secrets.sh set release/RELEASE_TOKEN <pat>`.

1. Merge a PR to `main` adding a new top heading to `CHANGELOG.md`
   (MAJOR/MINOR/PATCH per the README's rules) with a short summary.
2. `self-release.yml` fires on the changelog push: it runs the shared
   `tool/ci/release.sh`, whose `release_stamp_tree` hook stamps every internal
   `@main` → `@vX.Y.Z` in a detached commit, tags it, creates the release.
   `main` never carries the stamp.
3. Consumers' Dependabot opens one grouped PR each (after its cooldown); their
   own CI tests the bump before they merge.

Manual fallback: `make release` cuts a release from your own machine with your
own login (no token needed) — use it if the PAT lapses or to cut without a
changelog push. Never hand-tag `main` — the tag must point at the stamped commit.

## When a pinned asset breaks

`self-check.yml`'s pin-availability job (or `make pins-check`) failing means an
upstream pruned or repointed an asset. `self-upgrade.yml` refuses to bump over
a repoint (`verify-pinned` runs first). Fix by reviewing the new upstream
release and letting `tool/ci/upgrade.sh apply` recompute the hashes — never
hand-edit a hash in `versions.env`.
