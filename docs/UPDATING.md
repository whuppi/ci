# Updating whuppi/ci

Maintenance recipes: who bumps which pin, how a release is cut, and how to change each part of this repository. For how the pieces fit together, read [`ARCHITECTURE.md`](ARCHITECTURE.md); its *Setting up* section covers a new package. Steps that only whuppi can take are marked.

## Who bumps what

| Thing | Bumped by | You do |
|---|---|---|
| Tool and binary pins (`tool/versions.env`, the Dart SDK of the checks included) | `self-upgrade.yml`, a daily pull request | Review the hashes, merge, cut a release |
| The Ubuntu 20.04 cloud image of `capabilities/linux-vm` (and its sha256, in `tool/versions.env`) | by hand, as a decision: 20.04 has left standard support and nothing newer is published, so the upgrade job only checks each day that the file can still be downloaded | Nothing, unless the file is gone |
| A consumer's **pub dependencies** (every package folder) | the consumer's **Dependabot** (pub ecosystem only, one entry per folder) | Review and merge its grouped pull requests |
| **Every action `uses:` ref**, whuppi/ci and third-party, in workflows and composites | the `action-refs` job of the reusable `upgrade-check.yml` (opt-in) | Review and merge the one bump pull request it opens |
| A consumer's Flutter SDK and lockfiles | the reusable `upgrade-check.yml`: the flutter-sdk job bumps every `.fvmrc` in the repository (each app folder carries its own), and the lockfiles job refreshes every committed `pubspec.lock` outside `vendor/` | Nothing here |

A pin bump merged to `main` reaches nobody until a release is cut. Merging and releasing are separate, deliberate steps.

### One owner for every action ref

Dependabot's github-actions updater never reads `uses:` refs inside a composite `action.yml` ([dependabot/dependabot-core#6704](https://github.com/dependabot/dependabot-core/issues/6704), open). A consumer's vendored `row/action.yml`, and any third-party action pinned inside a composite, is invisible to it. Splitting action updates between Dependabot (workflows) and a sweep (composites) would also split the whuppi/ci pin, which the `pin-availability` gate rejects. So the opt-in `action-refs` job owns all of it: every `uses:` ref in `.github`, workflow and composite alike. It sweeps every whuppi/ci ref to the latest release (uniform by construction) and pins every third-party action to the latest SHA with `pinact`, which reads composites. Dependabot is left with pub dependencies only, the one thing nothing else here covers.

A consumer opts in by calling the reusable workflow with `sweepActions: true`, passing `CI_ACTIONS_TOKEN`, and dropping the whole `github-actions` ecosystem from its Dependabot config. The token is a personal access token with the Workflows scope, because the sweep writes `.github/workflows/`, which `GITHUB_TOKEN` cannot. Store it as an organization secret of the owner's organization.

## Cutting a release

**Once:** a `RELEASE_TOKEN` secret on the `release` environment, a fine-grained personal access token scoped to this repository with **Contents and Workflows read and write**. The stamp commit edits `.github/workflows/` files, and neither `GITHUB_TOKEN` nor a GitHub App token can carry the `workflows` scope. Set it in the environment's settings.

1. Merge a pull request to `main` that adds a new top heading to `CHANGELOG.md`, with a short summary. A release's migration steps are the arrow lines (`→`) of its entry. The heading's number follows the rules in the README: MAJOR when a consumer must change, MINOR for additions, PATCH for fixes and pin bumps.
2. `self-release.yml` fires on the changelog push. It runs the shared `tool/ci/release.sh`, whose `release_stamp_tree` hook stamps every internal `@main` to `@vX.Y.Z` in a detached commit, tags it and creates the release. `main` never carries the stamp.
3. Each consumer's Dependabot opens one grouped pull request (after its cooldown), and the consumer's own CI tests the bump before it merges.

**Manual fallback:** `make release` cuts a release from your own machine with your own login, so no token is needed. Use it if the token lapses, or to cut without a changelog push. Never tag `main` by hand: the tag must point at the stamped commit.

## Adding a capability

1. Create `actions/capabilities/<name>/`. The logic is a script there (`install_<tool>.sh`, or a verb and an object that say what it does) with a test beside it that runs offline on stubs and fakes. `action.yml` passes the inputs and calls the script. `capabilities/firefox` is the pattern. If it downloads a binary, pin the version and the sha256 of each platform in `tool/versions.env`, fetch through `tool/fetch_verified.sh`, and add a bump block and `asset_urls` entries to `tool/ci/upgrade.sh` so the daily upgrade job owns it.
2. Wire it into `actions/row-setup/action.yml`: an `if:`-gated call that uses `@main` (never a version tag) and reads `steps.row.outputs.<key>`, and add the key, with its default, to `tool/row_keys.txt`; put a `+` before it only if a run may override it, which holds for a key that changes how a run caches and never what the row proves (that file's header). `tool/ci/resolve_row_test.sh` fails when the keys of the file and the outputs that `row-setup` and `row-run` read differ.
3. Give it a check: `actions/capabilities/<name>/check_<name>.sh` with its test, which asks a machine that has the capability whether it is there as promised (`check_firefox.sh` is the pattern). `make check-<name>` runs it. Then name the check in `tool/support.yaml`, with its row key and a row for each system it serves, and run `make support-write`: the rows of `checks.yml` and `docs/SUPPORT.md` are written from that file, never by hand.
   - A capability whose check needs a step's output cannot be a row. It is still a row: the model's check names every capability it runs, and a stage or a fresh key is one of the check's values, never a job of its own. A job that is not a row is a static job, which may run no capability.
   - `make test-tools` finds the tests by their names, and `tool/ci/lint_actions.sh` says what the folder still lacks.
   - The check carries `timeout` (minutes, from a measured run), and every wait its scripts make has a limit in the block at the script's top (`: "${<FOLDER>_<WHAT>_LIMIT:=<seconds>}"   # what it waits for`), with a test that lets it expire. `docs/ARCHITECTURE.md`, "Time limits", has the levels.
   - Decide whether the key works inside `linux-vm`. When it does not, add it to the list in `actions/capabilities/linux-vm/check_row_for_vm.sh`.
4. Run `make check`, then cut a MINOR release. Consumers opt in by a key in a row; the change is additive and nothing breaks.

## Changing an interface

Inputs, secrets, and the contracts of jobs and steps are the compatibility surface of `actions/row` and of every reusable workflow. Renaming or removing an input, changing a default so that behavior changes, or renaming a gate job or a job of `pr-checks.yml` that a consumer's ruleset requires is a **MAJOR** release (the `Required checks` job of `pr-checks.yml` then fails until the ruleset is printed and applied again), with a CHANGELOG entry that spells out what consumers must change. Adding an optional input with a safe default is MINOR.

## Editing the shared release script

`tool/ci/release.sh` runs inside every consumer's release. Before you merge a behavior change, prove parity or intent on a real consumer checkout:

```bash
cd ../<consumer> && export GITHUB_REPOSITORY=<owner>/<consumer>
BRANCH=dev  bash ../ci/tool/ci/release.sh --check-versions
BRANCH=prod bash ../ci/tool/ci/release.sh --check-versions
```

Consumer-specific asset hashing belongs in the consumer's own `tool/ci/release_hooks.sh` (`release_extra_asset_hashes` prints `name<TAB>sha256` lines), never in the shared script.

## Editing the hooks or commit types

The hooks are tools: edit `tool/ci/check_commit_msg.sh` and `tool/ci/check_tracked.sh`, and the installer `tool/ci/install_hooks.sh`. An installed hook calls its tool through `tool/ci_tool.sh` at the package's pinned version, so a change reaches a clone at the next pin bump, with no reinstall. `tool/commit-types.txt` holds the commit types. A package reads it from the release it pins and keeps its own file only to override it.

## When a pinned asset breaks

When the `pin-availability` job of `checks.yml` (or `make pins-check`) fails, an upstream pruned or repointed an asset. `self-upgrade.yml` refuses to bump over a repoint (`verify-pinned` runs first). Review the new upstream release and let `tool/ci/upgrade.sh apply` recompute the hashes. Never edit a hash in `versions.env` by hand.

## Moving to 15.0.0

A commit that a tool authored, committed or is named in by a trailer now fails: the commit-msg hook refuses it, and so does the `Conventional Commit` job of `pr-checks.yml` for every commit of a pull request. A clone that has the hooks needs no reinstall, and no ruleset changes: the check is a step of a job that is already there.

- The tools are the rows of `tool/ai-tools.txt`; a row needs a comment with the page or public commit it was read from.
- A `name` row is a whole name a tool writes, so `Claude Dupont` passes. A person or a bot that commits under exactly a row's name goes in `commit-people-allow.txt` in the package's `tool/` folder, one exact `Name <address>` a line. The GitHub Actions bot and Dependabot are allowed by the check itself.
- `check=off` in `commit-people.conf` in the package's `tool/` folder switches the check off; no file, or `check=on`, leaves it on.
- A pull request is judged by the copies of both files on its base branch, so a change to them applies after it is merged.
- A package's `CONTRIBUTING.md` links [`COMMIT_PEOPLE.md`](COMMIT_PEOPLE.md), with the lines at its top.

## Moving a support model to 11.1.x

The support model gains three things; none is required.

- A computed range may name `needs_features: [<compat keys>]`, the compat keys its browser must have. Each raises that range's floor to its first version in the compat data, and no other range's floor. A model with it needs `--bcd` for `lock`, and `make support-write` after the lock is rewritten.
- A stated range may name `engine_of: <computed range>` with `engine` and `engine_version`, the engine its browser release runs, which its `source` must state for that release. The document prints them with the source.
- The row class of a row no longer depends on the order of `rows:`. A row that repeated a check's values on a second runner is `portability` as before, but the base is now the row on the first runner in `runners`. A model whose base sat on a later runner gets a different base row after `make support-write`.

## Naming the workflows a package watches

A package moving to 11.0.x names `Checks` (the `name:` of its checks workflow) in its three callers: `workflow_run: workflows: [Checks]` in its retry caller, and `workflows: Checks` in its `unattended-failures.yml` and `absorbed-failures.yml` callers, which require that input. The lint refuses a name that no workflow file of the package has, and the two watch scripts fail a run that names one, so a stale name stops the run with its message instead of passing over it.
