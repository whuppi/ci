# Updating whuppi/ci

Maintenance recipes: who bumps which pin, how a release is cut, and how to change each part of this repository. For how the pieces fit together, read [`ARCHITECTURE.md`](ARCHITECTURE.md); its *Setting up* section covers a new package. Steps that only whuppi can take are marked.

## Who bumps what

| Thing | Bumped by | You do |
|---|---|---|
| Tool and binary pins (`tool/versions.env`, the Dart SDK of the checks included) | `self-upgrade.yml`, a daily pull request | Review the hashes, merge, cut a release |
| The Ubuntu 20.04 cloud image of `capabilities/linux-vm` (and its sha256, in `tool/versions.env`) | by hand, as a decision: 20.04 has left standard support and nothing newer is published, so the upgrade job only checks each day that the file can still be downloaded | Nothing, unless the file is gone |
| A repository's **pub dependencies** (every package folder) | the repository's **Dependabot** (pub ecosystem only, one entry per folder) | Review and merge its grouped pull requests |
| **Every action `uses:` ref**, whuppi/ci and third-party, in workflows and composites | the `action-refs` job of the reusable `upgrade-check.yml` (opt-in) | Review and merge the one bump pull request it opens |
| A repository's Flutter SDK and lockfiles | the reusable `upgrade-check.yml`: the flutter-sdk job bumps every `.fvmrc` in the repository (each app folder carries its own), and the lockfiles job refreshes every committed `pubspec.lock` outside `vendor/` | Nothing here |

A pin bump merged to `main` reaches nobody until a release is cut. Merging and releasing are separate, deliberate steps.

### One owner for every action ref

Dependabot's github-actions updater never reads `uses:` refs inside a composite `action.yml` ([dependabot/dependabot-core#6704](https://github.com/dependabot/dependabot-core/issues/6704), open). A repository's vendored `row/action.yml`, and any third-party action pinned inside a composite, is invisible to it. Splitting action updates between Dependabot (workflows) and a sweep (composites) would also split the whuppi/ci pin, which the `pin-availability` gate rejects. So the opt-in `action-refs` job owns all of it: every `uses:` ref in `.github`, workflow and composite alike. It sweeps every whuppi/ci ref to the latest release (uniform by construction) and pins every third-party action to the latest SHA with `pinact`, which reads composites. Dependabot is left with pub dependencies only, the one thing nothing else here covers.

A repository opts in by calling the reusable workflow with `sweepActions: true`, passing `CI_ACTIONS_TOKEN`, and dropping the whole `github-actions` ecosystem from its Dependabot config. The token is a personal access token with the Workflows scope, because the sweep writes `.github/workflows/`, which `GITHUB_TOKEN` cannot. Store it as an organization secret of the owner's organization.

## Cutting a release

A release waits for the approval of the `release` environment, which `.github/reviews.yml` states ([Releases wait for a person](ARCHITECTURE.md#releases-wait-for-a-person)).

**Once:** a `RELEASE_TOKEN` secret on the `release` environment, a fine-grained personal access token scoped to this repository with **Contents and Workflows read and write**. The stamp commit edits `.github/workflows/` files, and neither `GITHUB_TOKEN` nor a GitHub App token can carry the `workflows` scope. Set it in the environment's settings.

1. Merge a pull request to `main` that adds a new top heading to `CHANGELOG.md`, with a short summary. A release's migration steps are the arrow lines (`→`) of its entry. A package holds a heading with `<!-- release: hold -->` while more changes join it, and takes the hold off in the last pull request that carries changes, before its last run: a pull request that starts a release takes every class, so one that only takes the hold off costs a full run for one line. The heading's number follows the rules in the README: MAJOR when a repository must change, MINOR for additions, PATCH for fixes and pin bumps.
2. `self-release.yml` fires on the changelog push. It runs the shared `tool/ci/release.sh`, whose `release_stamp_tree` hook stamps every internal `@main` to `@vX.Y.Z` in a detached commit, tags it and creates the release. `main` never carries the stamp.
3. Each repository's Dependabot opens one grouped pull request (after its cooldown), and the repository's own CI tests the bump before it merges.

**Manual fallback:** `make release` cuts a release from your own machine with your own login, so no token is needed. Use it if the token lapses, or to cut without a changelog push. Never tag `main` by hand: the tag must point at the stamped commit.

## Adding a capability

1. Create `actions/capabilities/<name>/`. The logic is a script there (`install_<tool>.sh`, or a verb and an object that say what it does) with a test beside it that runs offline on stubs and fakes. `action.yml` passes the inputs and calls the script. `capabilities/firefox` is the pattern. If it downloads a binary, pin the version and the sha256 of each platform in `tool/versions.env`, fetch through `tool/fetch_verified.sh`, and add a bump block and `asset_urls` entries to `tool/ci/upgrade.sh` so the daily upgrade job owns it.
2. Wire it into `actions/row-setup/action.yml`: an `if:`-gated call that uses `@main` (never a version tag) and reads `steps.row.outputs.<key>`, and add the key, with its default, to `tool/row_keys.txt`; put a `+` before it only if a run may override it, which holds for a key that changes how a run caches and never what the row proves (that file's header). `tool/ci/resolve_row_test.sh` fails when the keys of the file and the outputs that `row-setup` and `row-run` read differ.
3. Give it a check: `actions/capabilities/<name>/check_<name>.sh` with its test, which asks a machine that has the capability whether it is there as promised (`check_firefox.sh` is the pattern). `make check-<name>` runs it. Then name the check in `tool/support.yaml`, with its row key and a row for each system it serves, and run `make support-write`: the rows of `checks.yml` and `docs/SUPPORT.md` are written from that file, never by hand.
   - A capability whose check needs a step's output cannot be a row. It is still a row: the model's check names every capability it runs, and a stage or a fresh key is one of the check's values, never a job of its own. A job that is not a row is a static job, which may run no capability.
   - `make test-tools` finds the tests by their names, and `tool/ci/lint_actions.sh` says what the folder still lacks.
   - The check carries `timeout_minutes` (from a measured run), and every wait its scripts make has a limit in the block at the script's top (`: "${<FOLDER>_<WHAT>_LIMIT:=<seconds>}"   # what it waits for`), with a test that lets it expire. `docs/ARCHITECTURE.md`, "Time limits", has the levels.
   - Decide whether the key works inside `linux-vm`. When it does not, add it to the list in `actions/capabilities/linux-vm/check_row_for_vm.sh`.
4. Run `make check`, then cut a MINOR release. Repositories opt in by a key in a row; the change is additive and nothing breaks.

## Running a row on iOS 27

Only the `xcode-27` hosted image carries Xcode 27, so a row whose `ios-simulator-runtime` is an iOS 27 line of `capabilities/ios-simulator/runtimes.txt` runs on it; an older image refuses the version for having no Xcode that covers it. In the repository's support model, add the runner and point the row at it:

- in `runners`, `xcode-27: { title: macos-arm64, at: { system: macos } }`, and in `rows`, `runner: xcode-27`;
- `ios-simulator-model` a model the runtime has, as that file's `model` column names one;
- `xcode-27` under `self-hosted-runner: labels:` of `.github/actionlint.yaml`, since actionlint's bundled list may not know it;
- `make support-write`, which writes the label into the plan job's `runner-labels` and the rows.

On this image a booted iOS 27 simulator keeps the Mac overloaded for many minutes ([actions/runner-images#15553](https://github.com/actions/runner-images/issues/15553)), so the capability writes the daemons of `capabilities/ios-simulator/quiet_services.txt` off before the device's first boot, checks after it that they stay off, and waits until the Mac answers quickly again. That wait ends when `simctl` answers, not when the Mac is quiet: two runs of the Safari suite started at a one-minute load of 205 and 240, and Safari loaded its page in 29 and 32 seconds. Do not write a test that expects a quiet machine. An app under test on an iOS 27 row therefore runs without:

| Missing | A test that needs it |
|---|---|
| remote push (`apsd`) | registering for push notifications, a device token, receiving a remote notification, Web Push of an installed web app |
| widgets and Live Activities (`chronod`), wallpaper and lock screen (`PosterBoard`) | a widget, a Live Activity (`WidgetKit`, `AccessoryLiveActivities`) |
| Spotlight and search (`searchd`, `corespotlightservice`, `spotlightknowledged`) | indexing content for Spotlight, a search result (`CoreSpotlight`) |
| photo and media analysis (`photoanalysisd`, `mediaanalysisd`) | face or object grouping in the photo library, analysis of a video (`Photos`, `ContactsUI`) |
| Siri and Shortcuts (`siri.acousticsignature`, `siriactionsd`, `siriinferenced`, `siriknowledged`, `sirittsd`) | an app intent run by Siri or Shortcuts |
| Apple Intelligence (`intelligence*`, `generativeexperiencesd`, `fitnessintelligenced`) | on-device model features |
| App Store engagement prompts (`amsengagementd`) | an App Store prompt |

Speech synthesis works with `sirittsd` off: a page's `getVoices` and an app's synthesis into a buffer gave the same with it off and on, with the voices a simulator has, which hold none of Siri's.

A test that needs one of these runs on an older iOS row, whose daemons all run. Local notifications use no daemon of the list, but no row has tested them on iOS 27. The list goes when an image fixes the issue.

## Changing an interface

Inputs, secrets, and the contracts of jobs and steps are the compatibility surface of `actions/row` and of every reusable workflow. Renaming or removing an input, changing a default so that behavior changes, or renaming a gate job or a job of `pr-checks.yml` that a repository's ruleset requires is a **MAJOR** release (the `Required checks` job of `pr-checks.yml` then fails until the ruleset is printed and applied again), with a CHANGELOG entry that spells out what repositories must change. Adding an optional input with a safe default is MINOR.

## Editing the shared release script

`tool/ci/release.sh` runs inside every repository's release. Before you merge a behavior change, prove parity or intent on a real repository checkout:

```bash
cd ../<repository> && export GITHUB_REPOSITORY=<owner>/<repository>
BRANCH=dev  bash ../ci/tool/ci/release.sh --check-versions
BRANCH=prod bash ../ci/tool/ci/release.sh --check-versions
```

Repository-specific asset hashing belongs in the repository's own `tool/ci/release_hooks.sh` (`release_extra_asset_hashes` prints `name<TAB>sha256` lines), never in the shared script.

## Editing the hooks or commit types

The hooks are tools: edit `tool/ci/check_commit_msg.sh` and `tool/ci/check_tracked.sh`, and the installer `tool/ci/install_hooks.sh`. An installed hook calls its tool through `tool/ci_tool.sh` at the package's pinned version, so a change reaches a clone at the next pin bump, with no reinstall. `tool/commit-types.txt` holds the commit types. A package reads it from the release it pins and keeps its own file only to override it.

## Moving to 18.0.0

Do these on the branch that moves the `whuppi/ci` pins. A repository on an older release does the sections in between first, oldest first, on the same branch.

Move every `whuppi/ci` ref to `@v18.0.0`, the ones in `.github/row-steps.yml` too. Then run `bash tool/ci_tool.sh --root`, which fetches that release into `.ci-tool/`, and run `make support-write` after each change to the model. **An admin** marks a step that needs an admin of the repository or the organization.

**A draft runs no row.** Everyone does these; the workflow lint is red until 1 and 2 are done.

1. In every workflow with a gate, name all of `opened, synchronize, reopened, ready_for_review, converted_to_draft` in the `pull_request` types (or `pull_request_target`), and `edited` too in the one that calls `pull-request.yml`.
2. Name each gate as the README's "Start" shows: the name ends with the expression that says `, a draft: no row ran` on a draft. The ruleset does not change, since the name on a ready pull request is the same.
3. In `.github/dependabot.yml`, give `pub` one grouped pull request a month that is not rebased ([the form](ARCHITECTURE.md#a-package-that-consumes-it)); Dependabot opens no drafts.
4. A job of your own that runs rows on `pull_request` takes `if: github.event.pull_request.draft != true` (alone, or joined to its other condition with `&&`), and its workflow the five types of step 1. The lint is red until it does.

**The steps of a row read `env.CI_ROW`.** The generated rows jobs set `CI_ROW` from their row, and `make support-write` refuses (`row-steps`) a `.github/row-steps.yml` that still reads `matrix`: write `row: ${{ env.CI_ROW }}` for `row: ${{ toJSON(matrix) }}`, and `fromJSON(env.CI_ROW).make` for `matrix.make`. A job you write yourself keeps its `matrix`. A row whose `hardware` may draw needs `id: row` on the step that runs `actions/row`, and a step after it that reads the row's results needs `if: steps.row.outputs.gave-back != 'true'`.

**Caches.** Everyone does these.

1. Take these row keys off `tool/support.yaml` and out of `row-overrides` in `.github/row-steps.yml`: `cache-save`, `cache-backend`, `rust-cache`, `rust-cache-save`, `rust-ghcr-target`, `registry-cache-fresh`, `registry-cache-missing`, `rust-engine-key`, `rust-engine-glob`, `rust-vendor-root`, `pods-cache`, `pods-cache-target`, `pods-cache-fresh`, `stage-key` (and the model's `stage_key`), and every `artifact-cache` key, `artifact-cache-save` among them. A row that still carries one fails by the key's name. `rust-cache-key` stays, in lower case.
2. One key, `cache`, takes their place: `auto` (the default) saves on a protected branch and reads anywhere else; `read` never saves; `off` is for a row of a release you wrote by hand (the rows the tool writes for a release have it).
3. Our own compiled code is never cached, and `rust` keeps the outside crates alone, so a row builds from nothing what it took from a cache before. Give each such check the `timeout_minutes` of that build.
4. A save needs `packages: write`: in the model, give each check whose rows are to save `permissions: { packages: write }` and `permissions_why`. Without it the row warns and saves nothing. Saves happen on a protected branch alone.
5. Delete your caller of `cache-cleanup.yml`, which is gone, and take `retention-days` off your call of `registry-cache-prune.yml`.
6. Replace what the workflow lint now refuses: GitHub's own `cache` action (use `capabilities/registry-cache`), `Swatinem/rust-cache` (the row key `rust`), GitHub's own `stale` action (`auto-close.yml`). `astral-sh/setup-uv` takes `enable-cache: false`, `docker/setup-buildx-action` takes `cache-binary: false`, GitHub's `setup-java` takes no `cache` input. An action with no line in `tool/outside_actions.txt` of whuppi/ci is refused too: ask for a line.
7. Give every job that runs `actions/gate` the permission `actions: read`, in your checks workflow and in the one that calls `pull-request.yml`.
8. **An admin**, just before the merge: `gh cache delete --all`. After the first save on the protected branch, set the package `ghcr.io/<owner>/<repo>/cache` to Public in its settings; no API does this. A private repository caches nothing.

**A release waits for a person.** The workflow lint is red until steps 1 and 2 are done, and the `Required checks` job until step 3.

1. State every environment your workflows name under `environments:` in `.github/reviews.yml`, deploy workflows too ([the form](ARCHITECTURE.md#releases-wait-for-a-person)). A publish job whose environment is the branch needs each branch it can publish from. A public repository names at least one reviewer for its production environment, the one of `prod-branch` (default `prod`). A private repository whose GitHub holds no approval states `reviewers: none` with a `why` for each, the production one too. A repository with no `reviews.yml` writes the three review keys too, `approvals: 0`, `code_owners: false`, `dismiss_stale: false`.
2. Give the caller of `release.yml` `actions: read` beside `contents: write`, and `prod-branch` when your production branch has another name than `prod`; give the caller of `pull-request.yml` `actions: read`. Every job that publishes or deploys names a stated environment, or needs a job that does.
3. **An admin** runs `bash .ci-tool/tool/ci/print_environments.sh . | bash` from a checkout of this branch, and deletes the environments the file does not state, or states them.
4. A private repository on GitHub's free plan keeps its publishing secret as a repository secret ([`SECRETS.md`](SECRETS.md)), which every workflow of every branch can read.

**The virtual Macs.** Do these only where the repository is to use them; without the model key nothing changes.

1. In `tool/support.yaml`, set `virtual_macs: true`. It is the only switch: every Mac row of the repository runs in a virtual Mac, a pull request from a fork too. No variable turns it on or off.
2. In `.github/row-steps.yml`, give the image key by what the row says and by no machine's name, as the input `image-key` of `actions/row`, which hands it to the row's setup alone: `image-key: ${{ fromJSON(env.CI_ROW).needs_key == true && secrets.MACOS_VM_IMAGE_KEY || '' }}`. Do not give it in the step's `env`. A caller of `row-setup` and `row-run` on its own gives it in the `env` of `row-setup` alone. Then run `make support-write`, which writes the field `needs_key` on the rows that need it.
3. In the plan step, pass `holds-key: ${{ secrets.MACOS_VM_IMAGE_KEY != '' }}`. Without it the plan leaves out the jobs whose rows need the key and gives a machine that needs it no row.
4. In `.github/zizmor.yml`, allow the one secret that stands outside an environment, beside the `unpinned-uses` policy:

   ```yaml
     # secrets-outside-env: the key of the encrypted macOS image. Every macOS row that
     # needs it does, on pull requests of this repository too, so an environment with a
     # protection rule would stop them. It opens that image and nothing else.
     secrets-outside-env:
       config:
         allow:
           - MACOS_VM_IMAGE_KEY
   ```

5. **A stranger's rows that need the key.** Where a row needs the key, `make support-write` is red (`bad-strangers-block`) until the repository has the third workflow ([the form](ARCHITECTURE.md#a-strangers-rows-that-need-the-key)):
   1. Copy `.github/workflows/strangers.yml` from whuppi/ci, keep its marker lines and name it under `generated:`; the tool writes the rows and their step (`strangers_source` says where the tree goes when it is not the package folder).
   2. In the copy, set `branches:` to the branches your pull requests go into (`[dev, prod]`, say; as copied it says `main`, and the road never runs), and replace each `@main` outside the marker blocks with the release you pin.
   3. State `strangers: { reviewers: [...] }` under `environments:` in `.github/reviews.yml`, and add `strangers.yml` to `dangerous-triggers` in `.github/zizmor.yml`.
   4. **An organization admin** checks on the page of the secret `MACOS_VM_IMAGE_KEY` that the repository is given it.

   Then apply GitHub's side in this order, which needs no bypass. `strangers.yml` runs from the base branch, so it cannot run on the pull request that brings it.
   1. Right before the merge, **an admin** applies the environments (`print_environments.sh`, as above). Until the merge, other pull requests of the repository are red at `Required checks`, which finds an environment their tree does not state.
   2. Merge. `Required checks` passes with a notice for the new gate, since the base branch does not have its workflow yet.
   3. Right after the merge, **an admin** applies the ruleset of each branch (`bash .ci-tool/tool/ci/print_ruleset.sh . <branch>` prints it; the README, "What a merge needs", has the call), which now requires `gate: A stranger's key rows into <branch>`. Between the merge and this, every pull request is red at `Required checks`, by design.
   4. A pull request that was open before the merge gets the new gate when it is next pushed to, or closed and reopened.

   A pull request of Dependabot gets no key and no road: its own run leaves the rows that need the key out, with a notice.
6. A machine, and an Android phone beside it, reaches no address of its runner: a test that used a service of the runner runs that service in the machine, where the phone reaches it with `adb reverse`.
7. Pass no `virtual-macs` input; the workflow lint refuses it in a repository of whuppi.

**Mac jobs written by hand.** Everyone does these: the workflow lint refuses a Mac label written by hand in any workflow, in a `runs-on`, a matrix `runner` and a `runner` input's choices. Take macOS out of the choices of a manual run (`debug-ssh.yml`, say). Every other Mac job, in a release, a nightly run or a measurement, becomes rows the tool writes into that workflow:

1. In `tool/support.yaml`, make each make target of the job a check with a world and rows on the runners it needs, and name the workflow: `only_in: [sizes.yml]` runs it there alone, `also_in: [release.yml]` in the checks too. Name the workflow under `generated:`.
2. In the workflow, add a `plan` job and the marker blocks `runner-labels` and `rows-of-<check>`, as [Rows in a workflow of yours](../tool/support_matrix/README.md#rows-in-a-workflow-of-yours) shows, and give the matrix job `needs: [plan]`, `runs-on: ${{ matrix.runner }}` and `row: ${{ toJSON(matrix) }}`. Delete the matrix lines written by hand. The triggers, the conditions and the uploads stay yours.
3. Run `make support-write`.

For a job that ran `make sizes` on `macos-15`, once a week:

```yaml
# tool/support.yaml
generated: [.github/workflows/checks.yml, .github/workflows/sizes.yml]
checks:
  sizes: { group: sizes, title: Sizes, world: sizes, kind: budget, subject: artifact, timeout_minutes: 60, only_in: [sizes.yml] }
```

```yaml
# .github/workflows/sizes.yml, beside its own `on:`
jobs:
  plan:
    runs-on: ubuntu-24.04
    outputs:
      runners: ${{ steps.plan.outputs.runners }}
    steps:
      - uses: actions/checkout@v7
      - id: plan
        uses: whuppi/ci/actions/plan@vX.Y.Z
        with:
          event: ${{ github.event_name }}
          variables: ${{ toJSON(vars) }}
          holds-key: ${{ secrets.MACOS_VM_IMAGE_KEY != '' }}
          # support:begin runner-labels
          # support:end runner-labels
  sizes:
    needs: [plan]
    strategy:
      matrix:
        include:
          # support:begin rows-of-sizes
          # support:end rows-of-sizes
    runs-on: ${{ matrix.runner }}
    timeout-minutes: ${{ matrix.job_timeout_minutes }}
    steps:
      - uses: actions/checkout@v7
      - uses: whuppi/ci/actions/row@vX.Y.Z
        with:
          row: ${{ toJSON(matrix) }}
          image-key: ${{ fromJSON(toJSON(matrix)).needs_key == true && secrets.MACOS_VM_IMAGE_KEY || '' }}
```

Two things differ from a job written by hand. A matrix line is one make target, so a job that ran two in a row becomes one job for each. A make target takes an argument from a factor of its world alone, so a fixed argument becomes a target of its own.

## Moving to 17.0.0

Do these on the branch that moves the `whuppi/ci` pins. The changelog's Breaking lines name every change; here are the ones with more than one step.

**The archive** (a package that publishes to pub.dev). The workflow lint is red until step 1 is done.

1. Add the two targets to the Makefile, and run `make archive`. It names every entry of the archive that no table holds:

   ```make
   archive:
   	@DART="$(DART)" bash tool/ci_tool.sh tool/check_archive.sh
   archive-write:
   	@DART="$(DART)" bash tool/ci_tool.sh tool/check_archive.sh --write-size
   ```

2. For each entry decide: a line in `.pubignore`, or a row in your `tool/archive.tsv` with its reason. A row that names a file allows that file alone; one that allows a folder ends in its slash (`assets/`). A row is `kind`, `path` and `why`, separated by tabs; the head of [`tool/check_archive.sh`](../tool/check_archive.sh) has the kinds. Then run `make archive-write` for the size.
3. Add the check to `tool/support.yaml` with a row on one Linux machine, and run `make support-write`:

   ```yaml
   archive:
     group: pkg
     title: Archive
     world: <a world of yours with a Linux row>
     keys: { unread: keep }
     timeout_minutes: 10
     proves:
       - { name: archive-list, kind: lint, subject: artifact, data: [.pubignore, tool/archive.tsv] }
       - { name: archive-size, kind: budget, subject: artifact, data: [tool/archive.tsv], write: archive-write }
   ```

4. A caller of the shared `release.yml` changes nothing there, and takes out an archive check of its own. A release workflow of your own builds the file once with `make archive ARCHIVE_OUT=<file>` and uploads it with `pub publish --from-archive=<file> --force`.

**The support table** (a package with claims). Run `make support-lock`, then `make support-write`. A version with no name yet stops with `unknown-release`: its row is added in whuppi/ci. A range of a system that has no `tracks: native/<system>`, such as a second Linux line, says which one it speaks of with `releases: linux`.

**An example app's Apple team.** Take the `DEVELOPMENT_TEAM` lines out of its `project.pbxproj`. The simulator needs none; for a phone, pick your team in Xcode and do not commit it.

**The checks workflow.** Take `labeled` out of the `pull_request` types and out of `concurrency: group:`.

## Moving to 16.0.0

A gate's name now says what it judged, and a branch requires the gates judged for it ([why](ARCHITECTURE.md#what-a-gates-name-says)). The workflow lint fails until steps 1 to 3 are done, and the `Required checks` job until step 4. Do them in this order, on the branch that moves the `whuppi/ci` pins:

1. In the checks workflow, take `edited` out of the `pull_request` types and out of the concurrency group, and end the gate's name with the base branch:

   ```yaml
   gate:
     name: "gate: Checks${{ github.base_ref && format(' into {0}', github.base_ref) || '' }}"
   ```

   Copy the expression as it stands: the lint and `required_checks.sh` know this one form.
2. Add the pull request workflow from the README's "Start", as it stands there, with your branches. The job that calls `pr-checks.yml` no longer passes `prod-branch`, `dev-branch` or `hotfix-prefix`; a package that passed them passes them to `pull-request.yml`.
3. Run `make support-write` when the checks workflow is generated, and push. The run of the pull request now has `gate: Checks into <base>` and `gate: Pull request into <base>`, and its `Required checks` job is red: the ruleset still requires `gate: Checks`.
4. An admin changes the required checks of each protected branch's ruleset to the two names of that branch, in place, so that no branch is without rules for a moment. `tool/ci/print_ruleset.sh . <branch>` prints the names for a branch. Read a ruleset with `gh api repos/OWNER/REPO/rulesets/<id>`, replace the contexts of its `required_status_checks` rule, and send the same document back with `gh api --method PUT repos/OWNER/REPO/rulesets/<id> --input -`; every other setting stays as it was. A ruleset that covers several branches gets one ruleset for each branch first, since each branch now requires names of its own.
5. Run the failed `Required checks` job again, and merge.
6. Every other open pull request now waits for a gate its tree does not have. Update each from its base branch.

After a change of a pull request's base branch, push a commit or close and reopen it: the checks gate of the new branch comes from a new run.

## Moving to 15.0.0

Do steps 1 to 4 on a branch of your own that also carries the bump of the `whuppi/ci` pins; a step left out turns its check red. Do not add them to the sweep's pull request (`chore/action-refs`): that branch is made anew from the base and pushed with force every day, so your commits are gone the next day; close that pull request instead. A Dependabot pull request keeps a branch once another author has pushed to it.

This one move is still by hand: the upgrade job that runs for it is the old release's, which does not copy `tool/ci_tool.sh`. From 15.0.0 the sweep's pull request copies it.

1. Copy the new `tool/ci_tool.sh` into the package (`check_ci_tool.sh` prints the line that does it). The new shell lint reads it too, and the old copy has early successes without a reason. From the next move on, the upgrade pull request copies it; when you move the pin by hand, copy it with the line `check_ci_tool.sh` prints.
2. Shell lint. Install `shellcheck` and mikefarah's `yq` (not the Python wrapper of the same name, which `apt-get install yq` gives on Ubuntu) on every machine that runs it: a missing tool now fails the lint where it was skipped. Every explicit early success needs a `# passes: <reason>` comment on its line: an `exit` or `return` with 0, a variable or nothing, and a `|| continue`, `|| true`, `|| :`, `|| break` or `&& continue` on a test for a file, folder, tool or tag; a final statement needs none only under `set -e`. Where the script cannot say why it may pass, make it fail and name what is missing.
3. The support model, `tool/support.yaml`; `make support` fails until it is done:
   1. Rename the row-key map `capabilities:` to `keys:`, on a check, on a factor value and in `values_from`. Rename only that map: a world or a group named `capabilities`, and the paths under `actions/capabilities/`, stay.
   2. Give every check, a `local` one too, `kind` and `subject`, or a `proves:` list of named proofs that each have both. `kind` is `build`, `test`, `lint`, `sync`, `budget` or `strangers`; `subject` is `source`, `product`, `artifact` or `doc`. Take the first kind that answers yes: `budget` (a measured cost against a reference), `strangers` (a pinned program or data set that takes no part in the build decides), `test` (your code runs and assertions decide), `build` (your toolchain accepts it), `sync` (one side is written by a writer), `lint` (a rule read against files, including two sides written by hand). A row that holds several proofs, such as a guards target, names them in `proves:`.
   3. Give every `sync` and `budget` proof a `write:`, a make target that exists. The tool runs `make -n` on it.
   4. Give a proof its `data:` (tracked files). A check with rows that reads a file of the `unread` list, or proves a `doc` or an `artifact`, needs `keys: { unread: keep }`.
   5. A proof of an `artifact` needs a release workflow under `.github/workflows` (`release.yml` or another file with `release` in its name); and a job of one must run the check's make target (`make <target>` in a step that is not switched off or allowed to fail); the shared `release.yml` runs none, so a package that only calls it gives the proof the subject it has.
   6. A model with no `flutter:` range may leave `FLUTTER_PLATFORMS_REF` out of `tool/versions.env`.
   7. Run `make support-write`, then commit the generated workflow, `docs/SUPPORT.md` and `tool/support.plan.json`. The document says `tested` and `covered` where it said `run` and `pairs`, says `each place` in its grid headings, and has a new table of proofs.
4. Words. `tool/words_guard.sh` now refuses `capabilities: {`, `unknown-capability`, `capability-conflict`, `bad-kind`, `no-slow` and the old verdict cells in your prose. <!-- words-ok: names the retired words -->

A commit that a tool authored, committed or is named in by a trailer now fails: the commit-msg hook refuses it, and so does the `Conventional Commit` job of `pr-checks.yml` for the commits a pull request brings. It catches what tools write by default and is not a control against a person who hides one; review of `.github/` is what holds, so add a `CODEOWNERS` line for it. A clone that has the hooks needs no reinstall, and no ruleset changes: the check is a step of a job that is already there. So, in any order:

- The tools are the rows of `tool/ai-tools.txt`; a row needs a comment with the page or public commit it was read from.
- A `name` row is a whole name a tool writes, so `Claude Dupont` passes. A person or a bot that commits under exactly a row's name goes in `commit-people-allow.txt` in the package's `tool/` folder, one exact `Name <address>` a line. The GitHub Actions bot and Dependabot are allowed by the check itself.
- `check=off` in `commit-people.conf` in the package's `tool/` folder switches the check off; no file, or `check=on`, leaves it on.
- Set `since=<the commit that moves your pin>` in `commit-people.conf`, so that history from before the rule is not judged, or a promotion pull request fails on commits nobody can rewrite. A package whose pull requests are squashed names the tip of its base branch instead: the squash leaves the pull request's own commits out of that branch, and the check refuses to run in a clone that lacks the named commit. When the base branch has no `commit-people.conf` yet, the pull request's `since=` is used.
- A pull request is judged by the copies of both files on its base branch, so a change to them applies after it is merged.
- A package's `CONTRIBUTING.md` links [`COMMIT_PEOPLE.md`](COMMIT_PEOPLE.md), with the lines at its top.

Optional: a row that needs no Flutter SDK (a Rust-only or shell-only row) sets `fvm: false` in its `keys`, and its run script sets no `DART` and runs no `flutter doctor`; such a row cannot run inside `linux-vm`, and it cannot set `fvm-floor: true`. A package that ships Linux libraries may run `bash tool/ci_tool.sh tool/check_glibc_ceiling.sh --glibc <x.y> <library>...` on them.

## A new version of x86Sim

The release and our translator library go together: the library is built from the release's own commit with our changes, and `install_translator.sh` refuses one that was built for another version.

1. In `whuppi/x86sim` and `whuppi/dynarmic`, make a branch `ci/v<version>-patches` on the release's commit and on the translator commit it names (`external/dynarmic`), and put our commits on them. A commit that x86Sim took upstream is dropped. Rebase (three-way), never apply the patch files one after another: a file that fails takes every later one down with it. On x86Sim 0.24.2 (translator `dda48a97`) three of the seven translator commits conflict and four are clean, all three from upstream's `086cfd3d`, which saves an image without copying it:
   - "release the link records of a dropped block": upstream put the lookup-table insert behind `keeps_lookup_tables`, on the lines where ours files the block's link records.
   - "drop only the blocks whose bytes an invalidation touches": upstream replaced `block_ranges.AddRange` with `AddBlockRange`, on the two lines where ours widens the range.
   - "flush a full shared code cache and go on": upstream gave `DropLiveTranslations` a list of pinned pages (and `0ada4c6d` added a function beside it), where ours changes that declaration.
   A clean rebase is not a working one: the translator's tests and a long suite decide.
2. In `tool/versions.env`, raise `X86SIM_VERSION` with the AppImage's digest, set `X86SIM_SOURCE_COMMIT` and `X86SIM_TRANSLATOR_COMMIT` to the two branch heads, and empty `X86SIM_TRANSLATOR`.
3. Push that commit to the branch `publish/x86sim-translator`. The run builds the library, runs the translator's tests, publishes it and prints the line for `X86SIM_TRANSLATOR`. Put the line in.
4. A reader proves where the file came from with `gh attestation verify oci://<the pinned reference> --repo whuppi/ci`; the run it names is of the commit whose `versions.env` names the two source commits, and the archive's `SOURCES.txt` repeats them.
5. Run the x86Sim rows of `checks.yml` on every runtime they name, and one long suite, before the release.

**If you ever cache x86Sim's `data/` or `cache/` folder, put `X86SIM_TRANSLATOR`'s digest in the key.** x86Sim keys its saved translation images on the translator's codegen version, not on its build, and our commits do not change that number, so images made by another build of the library are taken as this one's and nothing says so. The same cache brings back the copy of the release tree that x86Sim runs, which it never copies again: `install_translator.sh` refuses a state folder that holds one.

## When a pinned asset breaks

When the `pin-availability` job of `checks.yml` (or `make pins-check`) fails, an upstream pruned or repointed an asset. `self-upgrade.yml` refuses to bump over a repoint (`verify-pinned` runs first). Review the new upstream release and let `tool/ci/upgrade.sh apply` recompute the hashes. Never edit a hash in `versions.env` by hand.

## Adopting the doc-samples tool

Optional: nothing changes for a package that does not run it. The rules, and how to write a sample, are in [`tool/doc_samples/README.md`](../tool/doc_samples/README.md).

1. Move the `whuppi/ci` pins to 15.1.0 or later.
2. Add the targets to the `Makefile`, and make `doc-samples` a part of `make check`:

   ```make
   doc-samples:
   	@DART="$(DART)" bash tool/ci_tool.sh tool/doc_samples/doc_samples.sh check
   doc-samples-write:
   	@DART="$(DART)" bash tool/ci_tool.sh tool/doc_samples/doc_samples.sh write
   doc-samples-web:
   	@DART="$(DART)" bash tool/ci_tool.sh tool/doc_samples/doc_samples.sh web
   ```

   Leave `doc-samples-web` out when no sample needs a browser: with no file under `test/doc_samples/web/` it fails. With one, it belongs in `make check` too, after `dart pub get`.
3. Put the code of each Dart sample in a file under `test/doc_samples/` and name it on its fence. The package's own format and analyze steps must read that folder. When it has a `pubspec.yaml` of its own, run `dart pub get` there first.
4. To move one document at a time, pass `--only <doc>` to `check` and `write`, and take it out with the last document: `check` reads every Markdown document that git tracks.

After an SDK bump that changes the formatter's style, format the files and run `make doc-samples-write`, so that the pages follow them.

## Moving a support model to 11.1.x

The support model gains three things; none is required.

- A computed range may name `needs_features: [<compat keys>]`, the compat keys its browser must have. Each raises that range's floor to its first version in the compat data, and no other range's floor. A model with it needs `--bcd` for `lock`, and `make support-write` after the lock is rewritten.
- A stated range may name `engine_of: <computed range>` with `engine` and `engine_version`, the engine its browser release runs, which its `source` must state for that release. The document prints them with the source.
- The row class of a row no longer depends on the order of `rows:`. A row that repeated a check's values on a second runner is `portability` as before, but the base is now the row on the first runner in `runners`. A model whose base sat on a later runner gets a different base row after `make support-write`.

## Naming the workflows a package watches

A package moving to 11.0.x names `Checks` (the `name:` of its checks workflow) in its three callers: `workflow_run: workflows: [Checks]` in its retry caller, and `workflows: Checks` in its `unattended-failures.yml` and `absorbed-failures.yml` callers, which require that input. The lint refuses a name that no workflow file of the package has, and the two watch scripts fail a run that names one, so a stale name stops the run with its message instead of passing over it.
