# Changelog

The standard for this file: [docs/CHANGELOG_STANDARD.md](docs/CHANGELOG_STANDARD.md)

## 18.0.0

Caches leave the GitHub Actions cache for one public package per repository, and a row builds our own Rust code from its checkout every time. Moving there is the arrows below: give the jobs that save `packages: write`, set the package to Public once, and delete the old Actions caches by hand. A release also waits for a person now, stated in `.github/reviews.yml`.

- **Breaking:** a draft pull request runs no row, and its gates are named `…, a draft: no row ran`, so the required checks wait until "Ready for review"; the workflow lint refuses a gate's workflow, or one with rows of its own, whose `pull_request` types do not name `ready_for_review` and `converted_to_draft`, and a job with such rows and no `if: github.event.pull_request.draft != true` → name `opened, synchronize, reopened, ready_for_review, converted_to_draft` in each, and give each gate the name `docs/UPDATING.md`, "Moving to 18.0.0", shows
- **Breaking:** ci runs only on machines that are thrown away after the job: `actions/hardware`, which every row passes, and `actions/debug-ssh` refuse every other runner → on a runner of your own, run each job in a fresh virtual machine or container and start its runner with `CI_THROWAWAY=true`; `mac-runner` does so from this release, so restart it
- **Breaking:** the steps of the generated rows jobs read the row from `env.CI_ROW`, and `make support-write` refuses a `row_steps` file that reads `matrix` → in `.github/row-steps.yml` write `row: ${{ env.CI_ROW }}` for `toJSON(matrix)` and `fromJSON(env.CI_ROW).<key>` for `matrix.<key>`
- **Breaking:** no cache uses the GitHub Actions cache any more; each repository keeps its own in the package `ghcr.io/<owner>/<repo>/cache` → set that package to Public after its first save, and run `gh cache delete --all` just before you merge the move
- **Breaking:** a private repository caches nothing, since only a public package is free → nothing to change; its rows fetch and build fresh
- **Breaking:** the row key `cache` (`auto`, `off`, `read`, `save`, `write`) replaces `cache-save`, `cache-backend`, `rust-cache`, `rust-cache-save`, `rust-ghcr-target`, `registry-cache-fresh` and `registry-cache-missing` → take those keys and their overrides off your rows, and set `cache: off` on the rows of a release
- **Breaking:** a cache is saved from a protected ref only, whatever the row says → protect the branch whose runs save, and grant its jobs `packages: write`
- **Breaking:** `rust` keeps the outside crates alone and no target folder, so every row compiles the vendored crates from its checkout → take `rust-engine-key`, `rust-engine-glob` and `rust-vendor-root` off your rows; `rust-cache-key` stays as the family, in lower case
- **Breaking:** the Flutter SDK, the pub packages and the Android SDK are fetched fresh on every row → take `sdk-cache-backend` and `avd-cache-backend` off a direct call of `fvm` or `android-emulator`
- **Breaking:** the capability `pods-cache` is gone, and the row key `stage-key` and the model key `stage_key` with it → take the `pods-cache` keys off your rows
- **Breaking:** `registry-cache` takes `slot` and `fallback: true` or `false` in place of `name` and a fallback tag, and refuses a slot with an upper-case letter or more than 100 characters → rename the inputs of a direct call; each archive is made once more
- **Breaking:** the capability `artifact-cache` is gone, with its row keys `artifact-cache`, `artifact-cache-name`, `artifact-cache-paths`, `artifact-cache-ready-files`, `artifact-cache-key-paths`, `artifact-cache-key-files` and `artifact-cache-make`, since our own compiled code is never cached → take the keys off your rows and give each such row the minutes of a build from nothing
- **Breaking:** the workflow lint refuses an environment that `.github/reviews.yml` does not state under `environments:` → state your environments with their reviewers, as `docs/UPDATING.md`, "Moving to 18.0.0", says
- **Breaking:** `pull-request.yml`'s `Required checks` job compares GitHub's environments with that file in both directions, and the first job of a release compares the one it uses, with the administrators' bypass off → apply `tool/ci/print_environments.sh` with an admin token
- **Breaking:** the shared `release.yml` does the tag, the release, the notes and the upload in one job behind the approval of the branch's environment; its jobs `Discover version`, `Git install note` and `Publish to pub.dev` are `Release and publish`, and its callers and those of `pull-request.yml` need `actions: read` → grant it
- **Breaking:** a private repository whose file names reviewers that GitHub does not hold there is refused before anything is written → make it public, state `reviewers: none` with a `why`, or take a plan that holds reviewers
- **Breaking:** a workflow job that publishes or deploys names a stated environment or needs a job that does, whatever its file is called → state the environments of your deploy workflows too
- **Breaking:** the secrets store sets no secret in an environment that differs from the file, and creates no bare one → state the environment first
- **Breaking:** the image key goes to `actions/row` as the input `image-key`, which hands it to the row's setup alone → move `MACOS_VM_IMAGE_KEY` from the `env` of the step in `row-steps.yml` to `image-key`
- **Breaking:** a virtual machine reaches no address of its runner, no link-local one and no platform address of the cloud, but name resolution and the ports of its phone, and the phone beside it reaches no more than it does → a row or a phone test that read a service of the runner, at `10.0.2.2` from the phone, runs that service in the machine
- **Breaking:** a pull request from a fork, or from Dependabot, no longer has its rows that need the image key on a hosted Mac: its own run leaves them out and a third workflow runs them in a virtual Mac after a click → add `strangers.yml` and the environment `strangers`, as `docs/UPDATING.md`, "Moving to 18.0.0", says
- **Breaking:** the workflow lint refuses, in a `pull_request_target` workflow with rows, a checkout, a secret beside the image key, a write permission, an unpinned action, a rows job with no environment and a row with no source → write it as `strangers.yml` is written
- **Breaking:** the results a virtual machine hands back are read through first, and a link, a path that leaves the folder or more than 512 MiB refuses them all → write plain files under `test-results/`
- **Breaking:** the workflow lint refuses a Mac label written by hand, in a `runs-on`, a matrix `runner` or a `runner` input, since the switch of the virtual Macs never moves it → let the model write the job: a row, with `also_in` or `only_in` for a workflow of yours, as `docs/UPDATING.md`, "Moving to 18.0.0", shows
- **Breaking:** the workflow lint refuses an outside action that has no line in `tool/outside_actions.txt`, and one that would write the Actions cache → use `enable-cache: false` with `astral-sh/setup-uv` and `cache-binary: false` with `docker/setup-buildx-action`; ask for a line for an action it does not know
- **Breaking:** `actions/gate` fails when the Actions cache holds an entry of the run's own ref → give the gate's job `actions: read`
- **Breaking:** the reusable workflow `cache-cleanup.yml` is gone → delete the workflow that calls it
- **Breaking:** `registry-cache-prune.yml` deletes a version with no tag after 2 days and every version after 30, `-latest` tags too, and a failed listing or delete is red → take the input `retention-days` off your call
- **Breaking:** with `virtual_macs` on, the support check refuses a macOS row that no virtual Mac runs unless the row or its check states `no_virtual_mac` with its `roadmap` line → state both, or give the row a place a machine serves
- Changed the processor a virtual Mac needs to be judged by `actions/hardware` before anything is fetched, from the machine's line of the table of places → call `actions/hardware` or `actions/row-setup` before `capabilities/macos-vm`
- Added drawn rows: a row that asks for a processor is a chain of up to 6 jobs that give back a runner that does not fit, and the gate judges the chain as one → in your `row_steps` file, give the step of `actions/row` the id `row`, and later steps that need results `if: steps.row.outputs.gave-back != 'true'`
- Added the model key `hardware` on a check, a value of a factor and a row: the processor a row needs, red when it is not met, and the one it wishes for → add it where a row needs or prefers a certain processor; a model without it changes nothing
- Added the key `no_virtual_mac` to a row of the model, which keeps that row on a hosted runner with its reason, and a row line of one table value takes it out of the `*` row → add it to a row that no virtual Mac can run
- Changed the walk of iOS runtimes to open a page in each version's Safari and to build the shared cache of a runtime the Mac already lists → give a walk the time for one page a version
- Changed a row with `free-disk-space` and an Android phone to keep the Android SDK, which the reclaim removed before and no phone could start without → nothing to change
- Added the row key `android-accel: none`, which boots the Android phone with no accelerator, by an Intel Mac or the x64 machine itself, with wider limits and no snapshot; it is not what a developer's Mac does → add it to a row that has to show a Mac's own boot of a phone
- Added the row field `needs_key`, true on a row that runs in a machine whose image needs the key, so a step that gives the key names no machine → in `.github/row-steps.yml` give `actions/row` the input `image-key: ${{ fromJSON(env.CI_ROW).needs_key == true && secrets.MACOS_VM_IMAGE_KEY || '' }}`, then run `make support-write`
- Added the model key `virtual_macs`, the one switch of the virtual Macs: when it is `true` every Mac row of the repository runs in one, a pull request from a fork among them → add it to `tool/support.yaml`, then run `make support-write`, as `docs/UPDATING.md`, "Moving to 18.0.0", says
- Added the model keys `also_in` and `only_in` on a check: the support tool writes its rows into the named workflows of yours, between `rows-of-<check>` markers, so a release, a nightly run or a measurement runs where the switch says → name each Mac job's make target as a check with one of them
- Changed the output of a virtual machine to stand between `::stop-commands::` and its end, so no line of the package's code is read as a workflow command
- Changed the arm64 virtual Mac's disks to answer a guest's sync without a write to the runner's disk, as the x64 machine's do, so rows that sync often run faster
- Changed a row's limit in an arm64 virtual Mac to 20 minutes of boot plus four times its hosted limit, so a row on a slow hosted processor finishes instead of failing at it
- Changed the sweep of `auto-close.yml` to a script of this repository in place of `actions/stale`, which kept its state in the Actions cache; the window and the notices stay as they were
- Added `tool/ci/print_environments.sh` and `tool/ci/check_environments.sh`, and the organisation secret `MACOS_VM_IMAGE_KEY` in `org.secrets`
- Fixed a macOS 27 virtual Mac with a screen losing one of its processors for as long as it ran: its driver read the capability list of the guest agent's serial port for ever. The machine that is started again with the screen no longer has that port
- Added to a failed simulator boot an account of itself, kept before the device is deleted: its log lines that name a migrator or a watchdog go to the job's log, its log files and crash reports to `test-results/`, which a failed row uploads
- Fixed `ios-simulator-runtime: newest` failing on a Mac whose newest iOS runtime is for one phone alone (iOS 27.1 has the iPhone Duo alone): it takes the newest runtime that has the row's phone, and the log names each newer one it passed over
- Fixed an iOS simulator that boots onto its lock screen, where it opens no app and every page failed with "Unable to launch": the device is booted once more, and fails by name if it stays locked
- Fixed an iOS runtime download failing at once when Apple's catalog is not reached: it is asked again for nine minutes, and the log says what Apple's hosts answer

## 17.0.0

A run says what it skipped and why, and nothing passes that did not run. An Android emulator row could be green although some of its tests never ran; such a row is red now and names them, so a row that turns red may show a fault that was there before.

- **Breaking:** a pull request that changes unread files alone takes the rows with `unread: keep` and no other, in jobs of their own that the plan table names → run `make support-write`
- **Breaking:** the support check refuses a proof of an `artifact` on a check whose rows delete the unread files, since the archive holds them → give the check `keys: { unread: keep }`
- **Breaking:** the changelog check refuses a dev heading that does not end in `-dev.0`, a number lower than the bullets ask for since the last version of either lane, and a stable heading without the numbers of the newest dev release → renumber the open heading
- **Breaking:** the workflow lint refuses `labeled` and `unlabeled` on a workflow with a gate, since a label's run stood in for the real one → in your checks workflow take `labeled` out of `types:` and the `labeled` exception out of `concurrency: group:`; a test label counts from the next run on, so press "Re-run all jobs"
- **Breaking:** `artifact-cache` saves its archive right after its build and no longer after the row's target, and its key holds `make`, `paths` and `ready-files` → name every target whose file the rows share in `artifact-cache-make`, and that file in `artifact-cache-ready-files`; take the keys off a row whose target builds its own; each archive is built once more
- **Breaking:** the shared `release.yml` runs your `make archive` on the stamped tree before the tag, and uploads the file it checked → add the target, `tool/archive.tsv` and its row, as `docs/UPDATING.md`, "Moving to 17.0.0", says
- **Breaking:** the workflow lint refuses a `pub publish` that packs the tree at the upload, and a job that ends less than four minutes after its hand-written row → upload with `--from-archive`; raise the job's `timeout-minutes`
- **Breaking:** the capability `xcode-cache` is gone, since an archive of an older runner image fails the build and one of the same image saved no measurable time → take `xcode-cache`, `xcode-cache-target` and `xcode-key-extra` off your rows, and delete the caches whose key starts with `xcode-`
- **Breaking:** the support table says each version as people know it, in the columns Oldest and Newest: Android `7.0, API 24 (2016)`, macOS `Monterey 12 (2021)`, Chrome `92 (2021)`, glibc with the distributions that carry it, and a line of its own for Intel Macs → run `make support-lock` and `make support-write`
- **Breaking:** the tracked-files check refuses an Apple team in the Xcode project of an example app, since it is one person's → take the `DEVELOPMENT_TEAM` lines out and give the team to the build
- **Breaking:** an own machine takes a pull request only when its author and the person whose push started the run are both in the organization variable `OWN_RUNNER_AUTHORS`, since a branch of Dependabot is a branch of the repository → with a machine of your own, set it to a JSON list of logins, such as `["ann"]`; without it every job runs on hosted runners
- Added `releases: <system>` for a range in `tool/support.yaml` that tracks no system, so its versions get their names and years too
- Added `tool/check_archive.sh`, which holds the files and the size of the archive pub would upload to a table with a reason for each
- Added a line at the start of each row with the processors, the memory and the load of its machine, so that a slow row can be told from a slow machine
- Added `release.sh --stamp-tree`, the edits of a release's tree for a job that builds before the tag exists
- Added the cause to an iPhone row that lost its page or never got one: `actions/row` says whether the page's process, Safari's network process or Safari itself ended, or the page was reloaded, with new crash reports, and keeps it in the row's artifact
- Changed the support check to name a file that no `seams.runs_on` entry names when its calls count for more systems than the lock has them for, which only `lock` noticed
- Changed the support check to follow a call of a whuppi/ci workflow, so `artifact` proofs count for a package that calls the shared `release.yml`
- Changed the plan to read a pull request's labels when it runs, `hosted-runners` too; when it cannot, the run takes every class on hosted runners. A private repository's plan job needs `pull-requests: read`
- Changed the iOS simulator's boot: one that the simulator calls failed (`Data Migration Failed`), or that says nothing new for `IOS_SIMULATOR_STILL_LIMIT` seconds (210), is made again once, on a new device of the same kind, with a warning that says why; a slow boot that reaches the whole limit still fails at once
- Changed a pull request whose merge starts a release to take every class, into `dev` as into `prod`, so a dev release is tested like a stable one; one notice says the version and the jobs for each class and runner label
- Changed `phone_browser.sh` on a row with an iOS simulator to save one screen and the web processes of each browser before it closes it, for at most ten seconds, which `actions/row` prints
- Changed a row with an iOS simulator that reaches its limit to save that evidence before the simulators are shut down, in the minutes that `job_timeout_minutes` gives the job past its row
- Fixed the Android teardown watchdog cutting a run in the middle of a test that prints nothing for a minute — it ends Flutter's debug service only once the test report says that the run is over
- Fixed an Android emulator row passing with tests that never ran, because the console had a tick for them — the verdict comes from the JSON report alone, and from the command's exit code, which must be 0
- Fixed an Android emulator row passing when its run ended between two tests or two files — each file must have run as many tests as the report counts for it
- Fixed a test that failed after it had finished passing an Android emulator row, and a report left from an earlier run speaking for this one
- Fixed the watchdog ending an `adb uninstall` that a run needs before its next test file — it ends an adb call only when it is still there 30 seconds later
- Fixed `artifact-cache` losing a finished build when the row's target failed or was cancelled, and saving an archive without a file that `ready-files` names
- Fixed the support table's link drawn as a row of the table — the empty line before it was dropped when the block was written
- Fixed `report-json` naming only one report — a target that runs `flutter test` more than once names each, separated by spaces, and one that is missing or red fails the row
- Fixed iOS 16.0 to 16.4, 17.0 to 17.5 and 18.0 not being downloaded on `macos-15`, whose oldest Xcode boots them and cannot fetch a runtime by its version — the newest Xcode is asked, then the next lower one, and the first lines of a refusal are printed too
- Fixed iOS 26.3.1 often not booting within its limit on `macos-15` — a runtime that a row fetches gets its shared cache before the first boot, as GitHub's own images do it, and Xcode 26 is asked for the image of the Mac's processor, without which it finds no iOS 26
- Fixed a step after an iOS simulator's boot running out of time on a Mac still busy with it — `capabilities/ios-simulator` waits after every boot, and no longer on iOS 27 alone, until the Mac answers `simctl` quickly
- Fixed a pinned download failing when its transfer broke off (`curl: (56)`) — it is made again, three times at most; a 404 is not
- Fixed `phone_browser.sh` leaving Safari open when it was ended before the page had opened

## 16.1.1

- Fixed a row waiting until the job's limit for a phone that never answers — every `adb` and `simctl` call of the capabilities, the phone browser script and their checks ends at a limit and names the call
- Fixed an iOS simulator that stops halfway through its boot holding the job until it is cancelled — the boot ends at `IOS_SIMULATOR_BOOT_LIMIT` seconds, and the row prints what the device waited on, the booted devices and the load of the Mac
- Fixed the retry giving up on a run when GitHub answers one of its calls with a server error — such a call is made again for three minutes, and a re-run that GitHub took all the same is not asked for twice

## 16.1.0

- Added iOS 27.0, 27.1, 27.2 and 27.3 to `capabilities/ios-simulator`, on the `xcode-27` hosted image, which the plan job now resolves as a runner label; a package's iOS 27 row is described in `docs/UPDATING.md`, "Running a row on iOS 27"
- Changed `capabilities/ios-simulator` on iOS 27 alone: the daemons of its `quiet_services.txt` are off from the first boot and the job waits for a Mac that answers quickly, since that simulator overloaded it → an app under test has no push, widgets, Spotlight, photo analysis, Siri or Apple Intelligence; `docs/UPDATING.md`, "Running a row on iOS 27", lists them
- Fixed the iOS runtime rows and the simulator check asking `simctl` for its list of runtimes after a boot, a call that can take minutes on a busy machine and that they did not need
- Fixed a runtime made for one phone alone being taken over the one that has the row's model, when a machine lists two of one version
- Fixed a row whose make target hangs ending with no log, since about 38 seconds were left to end it and upload the results → update the pin and run `make support-write`: a generated row's job runs for `job_timeout_minutes`, 4 minutes more than its `timeout_minutes`, and the target keeps its time
- Fixed a hung make target leaving processes behind — its whole process group ends at the limit, a runner's simulators are shut down, and the row prints how long the steps after the target took

## 16.0.1

- Fixed Android emulator rows on Intel Macs failing at the first key press, which was sent before the phone could take input — the capability now waits for the boot's broadcasts and a focused window, and a phone that refuses input prints its log, the load and the focused window
- Fixed `debug-ssh` reporting a tunnel as open at an address nobody can reach, now that the relay bore.pub is gone — it opens a Cloudflare quick tunnel, a tunnel that does not open fails the step, and `connect.sh` takes the job's new line, `<host> ssh-ed25519 <key>`, which the hold step's printed command now has a place for
- Fixed a run with several `debug-ssh` jobs of one system keeping the login of one job alone — each tunnel's artifact is named for its own host, `ssh-info-<words>`, and `connect.sh` takes the one that the line names
- Fixed `debug-ssh` on a Windows runner never uploading its login, so `connect.sh` could not find the tunnel while the step was green — the files are in the runner's temp folder, and an opened tunnel with no login to upload fails the job
- Fixed an Android Firefox row whose large suite sometimes never loaded and ended with "Timed out waiting for browser to load test suite" — Firefox stopped the page's script for running too long, and the emulator's Firefox now has no such limit, like the desktop Firefox that `dart test` starts
- Fixed a failed Android row not saying whether adb lost the phone — its report counts the `connection terminated` lines of the adb server's log, 0 included, and `actions/row` keeps that log in the artifact `phone-screens-<the row's name>`

## 16.0.0

A green gate has always judged everything its pull request must pass: an edit of a pull request no longer starts a small run under the name of the full one, and a branch requires the gates that were judged for it.

- **Breaking:** on a pull request a gate is named `gate: <workflow> into <base branch>`, and the workflow lint refuses any other name there → end each gate's name with the expression in `docs/UPDATING.md`, "Moving to 16.0.0", then change each ruleset's required checks
- **Breaking:** the jobs that read a pull request (title and commit authors, promotion chain, required checks) left `pr-checks.yml` for the new `pull-request.yml`, with the inputs `prod-branch`, `dev-branch` and `hotfix-prefix` → add the pull request workflow of the README, which has a gate of its own and runs on `edited`
- **Breaking:** the workflow lint refuses a workflow with a gate that runs on `edited`, unless it is the one that calls `pull-request.yml` → take `edited` out of the checks workflow's types and its concurrency group
- **Breaking:** `print_ruleset.sh` prints one ruleset for each branch, named `merge rules: <branch>`, and `required_checks.sh` takes the base branch as its second argument → change the required checks of each branch's ruleset to that branch's two names, in place
- Changed `actions/plan` to give an edited pull request the classes of any other run, so that no run of a checks workflow takes fewer classes than its pull request asks for
- Changed `actions/gate` to judge a workflow with no plan: given no `jobs`, every needed job must succeed
- Fixed a pull request showing "All checks have passed" while its rows were queued or red, after an edit of its title or description — the edit's run skipped every row and ended with a green `gate: Checks`, the required check
- Fixed the retry running a failed run of a commit that a newer push had replaced, whose new attempt cancelled the jobs of the newer commit — a pull request's run is run again only while its commit is the head of a pull request
- Fixed Firefox for Android showing its welcome screen over every test page, which on some boots of the emulator got no animation frames, so a test that waited for one hung — `phone_browser.sh` now opens Firefox without that screen, and a phone page that loads and is not drawn fails the row by name
- Fixed Chrome on an Android 13 or later emulator asking for notifications over the middle of every test page — `phone_browser.sh` grants Chrome that permission before it opens the page, and a grant that fails is named
- Fixed the report of a failed Android browser row showing the phone's home screen, since the test program had closed the browser — the screen is saved every 20 seconds while the command runs, and a failed row keeps the newest four, named by their UTC time
- Fixed the pictures of a failed phone row being lost with the machine — `actions/row` uploads them as the artifact `phone-screens-<the row's name>`, kept for seven days, for the Android emulator and the iPhone simulator, and the job needs no new permission
- Fixed a phone's browser staying open when the test program ended `phone_browser.sh` right after it said that the phone has the page — it now says so after it can be ended cleanly

## 15.1.0

- Added `tool/doc_samples/`, which holds each Dart sample of a package's Markdown documents equal to a region of a Dart file: `check` refuses an unproven or changed sample, `write` fills the pages, `list` prints every fence, and `web` compiles the browser samples; nothing changes for a repository that does not run it

## 15.0.2

- Fixed iPhone simulator rows failing with "Simulator device failed to open" before any test ran — the row's command now starts once Safari has loaded a page, within ten minutes, or the setup fails and says how far the page came
- Fixed Android browser rows ending in "Timed out waiting for browser to load test suite" with an empty crash log — the browser loads a page before the command, within five minutes, and a failure prints its log, the screen's activity and the machine's load
- Fixed a phone's browser that takes an address and never asks for it holding a row until its tests time out — during that proof the page is closed and opened again, with a warning
- Fixed a failed phone page leaving nothing to look at — a screenshot is saved in `test-results/`, as `ios-simulator-page.png` or `android-browser-page.png`
- Fixed `platforms_gate.sh` failing a package whose dependency is not on pub.dev yet and is a path in `pubspec_overrides.yaml`, a file pana sets aside — the gate now uses its path overrides, in place of the pubspec's own as pub does
- Fixed the advice on `since=` in `commit-people.conf` for squashed pull requests — name the tip of the base branch, since the squash drops the commit that moves the pin

## 15.0.1

- Fixed `write` and `check` always answering `stale-lock` for a range with `needs_features`, since they compared the lock with one rebuilt without its features — nothing changes for a repository
- Fixed three tests that passed with the fault they guard against still in place: a pull request judged from an older base commit, a dotted model name as a commit's author, and `make test-tools` finding no test — nothing changes for a repository

## 15.0.0

A green check means that something was judged, every check of a support model states what it proves, a commit a tool authored is refused, and one word names one thing.

- **Breaking:** `lint_shell.sh` fails each explicit early success with no `# passes: <reason>` comment: an `exit` or `return` of 0, a variable or nothing, and `|| continue`, `|| true`, `|| :`, `|| break` or `&& continue` on a look for a file, folder, tool or tag → when you move the pin, make the check fail there, or add the reason; copy the new `tool/ci_tool.sh`
- **Breaking:** the commit-msg hook and `pr-checks.yml` fail a commit whose author, committer or trailer is a tool of `tool/ai-tools.txt`; it catches what tools write by default → set `since=` in `tool/commit-people.conf` to your pin move; see `commit-people-allow.txt` for a person
- **Breaking:** `lint_shell.sh` fails when `shellcheck` or `yq` is not installed, where it skipped that check with a warning → install both on each machine that runs the lint
- **Breaking:** every check of `tool/support.yaml`, a `local` one too, states `kind` and `subject` or names its proofs in `proves:`, and the tool refuses a check without them → add them to each check, then `make support-write`
- **Breaking:** a `sync` or `budget` proof with no `write:`, a writer the Makefile lacks, untracked or deleted `data:`, a doc proof without `keys: { unread: keep }` and an artifact proof that no release job runs are refused → fix each named problem
- **Breaking:** the row-key map `capabilities:` of a model is `keys:`, and the problems `unknown-capability` and `capability-conflict` are `unknown-key` and `key-conflict` → rename the map on checks, values and `values_from`
- **Breaking:** the support document says `tested` and `covered` instead of `run` and `pairs`, and the words guard refuses the retired words → run `make support-write` and fix any line the guard names
- Changed the upgrade pull request to replace `tool/ci_tool.sh` with the new tag's copy when it moves the pin; a move made by hand copies it by hand
- Added `tool/check_glibc_ceiling.sh`: a Linux library that asks for a newer glibc, libgcc or libstdc++ than a floor allows fails, with the versions and symbols named, and the floors are a table of this repository
- Added the row key `fvm` (default `true`): a row with `fvm: false` installs no Flutter SDK, and its run script sets no `DART` and runs no `flutter doctor`; it cannot run in `linux-vm` or ask for `fvm-floor`
- Added a table of proofs to the support document, with each proof's data, writer and rows, and the release workflow that runs each proof of an artifact
- Changed `lock` to need no Flutter file when no range has `flutter:`, so such a repository may leave `FLUTTER_PLATFORMS_REF` out
- Fixed release and upgrade steps that passed without doing their work — stamping asset hashes with no `gh`, Release or assets, the Flutter SDK bump with no release index or pin, and `--check-versions` with no `CHANGELOG.md` now fail
- Fixed messages and key paths of the support tool that said `extraCalls` where they meant `needs` or `extra_calls`

## 14.0.0

- **Breaking:** every list a row can carry splits at any whitespace, so an entry can hold no space, and an `artifact-cache` path, ready file or key file with one is read as two → rename it to a path with no space; a list of lines keeps working
- **Breaking:** the workflow lint refuses a job that calls a reusable workflow without every permission the workflow's jobs ask for, which GitHub refuses at startup → grant each scope the finding names, such as `contents: read` on a caller of `auto-close.yml` or `issues: read` on one of `upgrade-check.yml`
- Fixed Chrome on an Intel Mac (`macos-15-intel`) failing with `Bad CPU type in executable`: the capability installed the arm64 build on every Mac, and now picks by the runner's architecture; a floor there needs the new `*_MACOS_X64` pins, and a machine with no build is refused by name
- Fixed the system Chrome path on macOS keeping the machine's own Chrome when the image already held the pinned build: whatever starts Chrome from that path ran another one, `dart test` without `CHROME_EXECUTABLE` too. The launcher is now always put there, and the check asks both paths
- Added `row-overrides` on `actions/row`, `row-setup` and `row-run`, a JSON object whose keys win over the row's, only for the caching keys (`cache-save`, `rust-cache`, `rust-cache-save`, `artifact-cache`, `artifact-cache-save`, `registry-cache-fresh` and `pods-cache-fresh`), since an override of what a row proves would make its name and the support table untrue
- Fixed a gate that needs `pr-checks.yml` ending red on every push and scheduled run: its title, promotion and required-checks jobs now run only on a pull request
- Added `on_forks` on a check with a write permission: its rows also run on a fork's pull request, where GitHub lowers the token to read and `registry-cache` saves nothing
- Fixed `release.sh` writing a version over every `<package>:` line of the README, which broke `hooks: user_defines:` blocks in released packages; a key with indented children is now left alone, and a bare or versioned dependency line is still stamped

## 13.0.2

- Fixed iOS simulator rows with an empty `runtime` booting a device that nothing named or waited for, so `test-device` found no phone: the device is now booted and ready and named in `IOS_SIMULATOR_UDID` and the `udid` output, as with a `runtime`

## 13.0.1

- Fixed a push of new commits to a pull request with a `test-` label running that label's rows while `triage.yml` took the label off for that same push: on new commits a request label adds no rows, and they run when the label is added again

## 13.0.0

- **Breaking:** `tool/ci/print_ruleset.sh` prints two rulesets, one a line: merge commits only into the production branch, squash merges only into every other, each with a `pull_request` rule even without `.github/reviews.yml`, and the `Required checks` job fails a branch that allows another method → delete the "merge rules" ruleset, then apply each line: `bash tool/ci/print_ruleset.sh . dev prod | while read -r r; do gh api --method POST repos/OWNER/REPO/rulesets --input - <<< "$r"; done`

## 12.0.7

- Fixed Windows rows running every test's temp files on the image's C: drive while the workspace is on D:. The row's env file now points `TEMP` and `TMP` at a folder under `RUNNER_TEMP`; a small write and rename measured 4.5 ms on C: against 0.5 ms on D:

## 12.0.6

- Fixed Linux Firefox before 124 crashing on Ubuntu 24.04 with AppArmor user-namespace restrictions — the install now exports `MOZ_ASSUME_USER_NS=0` for the row from the pinned version
- Fixed iOS simulator rows where `xcrun` used the image's default Xcode while the runtime was booted with another — the chosen Xcode's `DEVELOPER_DIR` now reaches every later step of the row
- Fixed phone browser opens outlasting the test runner's page-load timeout and hiding which bound failed — `PHONE_OPEN_LIMIT` now defaults to 150 seconds and retries stay inside it

## 12.0.5

- Fixed the Linux Firefox install refusing every Firefox since 12.0.4: it read `libxul.so` without Firefox's own folder on the library path, so Firefox's own libraries (`libgkcodecs.so`, `liblgpllibs.so`) counted as missing; only a system library can be missing now

## 12.0.4

- Fixed the Linux Firefox install failing for floor builds that link `libdbus-glib-1.so.2`: it reads `libxul.so` with `ldd` and installs the Ubuntu package that provides each missing library, failing with the library's name when no package is known

## 12.0.3

- Added `slowdowns` to a support world: a list of `at` regions and `slowdown` factors, the first match multiplying into a row's slowdown so one version class of one browser states its factor without changing the browser's other rows

## 12.0.2

- Fixed the Firefox for Android install leaving `navigator.storage.persist()` unsettled: it now writes the two Gecko prefs that answer the prompt through the GeckoView config file and sets the package as the debug app, reading both back from the device
- Fixed a pushed pull request leaving its old run's rows running past the cancellation: the generated rows jobs now use `!cancelled()` in place of `always()`, so a cancelled workflow stops them while a failed job still lets them run

## 12.0.1

- Fixed a cache round trip that failed whenever only its restore was rerun ("re-run failed jobs" after a runner shortage): the registry cache's key names the run, not the attempt, and the CocoaPods restore reads the exact key its save stage reported
- Fixed guards passing a path they could not read: the words guard, the changelog check, the support tool's source, seam, `--native` and `--system` paths, and the required-checks, internal-refs, tracked-files, commit-message and test-report scripts refuse a missing or unreadable named path with exit 2, naming it, where one exited 0 and read nothing

## 12.0.0

- **Action:** a package whose native seam holds files for different systems adds `seams.runs_on` to its `tool/support.yaml`: each entry names files (a path, or a name with `*` in its last part) and the systems they run on → list every file that runs on fewer systems than the range tracks; the wall checks the rest
- **Breaking:** the support tool reads a package's native symbols from `tool/native_symbols.yaml` beside its model, and whuppi/ci's `data/native_symbols.yaml` is deleted → a package with `dart:ffi` lookups adds that file with the rows for the symbols it calls, its Apple and Windows rows included, and removes no other
- **Breaking:** a typed `android` or `linux` value in a symbol table is refused, since both floors are computed from the vendor's files → delete those values; the package pins `BIONIC_REF`, the six `BIONIC_*_SHA256` values, `GLIBC_REF` and the two `GLIBC_*_SHA256` values in `tool/versions.env`
- **Breaking:** a symbol row whose `page` names a branch, `refs/heads/`, `/main/` or `/master/`, is refused → name a commit id, a release tag or an SDK version
- **Breaking:** a native call counts toward a range only for the systems of the files that make it, and a tracked system in that set with no value is `missing-system-value` → give the row the value or except the call; a file that no `runs_on` entry names runs on every tracked system
- **Breaking:** a file narrowed by `runs_on` may be reached only by a file that runs on no more systems, or by a selector that tests the platform with `Platform.isX` (joined by `||`) before each use of its names → `narrow-file-reached` names both files
- Added `native.<symbol>` as the name of a native call in an exception, so a lookup that a `providesSymbol` check guards can be excepted
- Added the `stale-symbol` check: a row that no scanned native call uses is refused
- Added the android floor from bionic's map files and the linux floor from glibc's abilist files, each at its pin, with `lock --system DIR` for the folder they are read from
- Added the `bionic` and `glibc` groups to `shared-pins`: the head of platform/bionic moves when one of its six files changes, and the newest glibc tag moves with its two abilists
- Changed the words guard to read the repository's own `tool/words.tsv` beside ci's table, and to refuse a pattern that both tables hold
- Fixed CocoaPods, Rust and artifact cache saves failing with `Path Validation Error` — a nested post step read the outer composite's inputs, so their paths and keys come through `GITHUB_ENV` and a lint refuses that pattern
- Fixed iOS 26.4, 26.4.1 and 26.5 failing on macos-15 — they run on macos-26, and the action chooses the image Xcode whose simulator SDK covers the runtime, setting `DEVELOPER_DIR` for its install and boot
- Fixed the iOS runtime walk hanging after a failed `bootstatus` or after `Finished` — a terminal status other than `Finished` fails its version at once naming the status, and the command limit ends a hung `bootstatus` and the simctl calls after it

## 11.1.3

- Added iOS 15.0 to `getxattr`, `setxattr` and `removexattr` in the support tool's table of native symbols: the iOS SDK declares them in `sys/xattr.h` with no availability mark, so they are there from the SDK's minimum deployment target, as the table already reads `open` and `close`

## 11.1.2

- Added `getxattr`, `setxattr` and `removexattr` to the support tool's table of native symbols, each from macOS 10.4, the first version Apple's manual page names; the table has no iOS entry, since no source states one yet

## 11.1.1

- Fixed the upgrade pull request action failing with `INPUTS_LABEL or INPUTS_LABEL_ROLE is not set` for every caller that names its label by `label-role`, since it never passed the role to its script; the scheduled pins, Flutter SDK, lockfile and action-ref upgrades and any package that calls `upgrade-check.yml` were affected

## 11.1.0

- Added `needs_features` to a computed range of the support tool: the compat keys its browser must have, each raising that range's floor and no other's; the lock holds their first versions as `features`
- Added `engine_of` on a stated range of the support tool, with the `engine` and `engine_version` its source states for that browser release; the document prints them with the source
- Added the `macos-26` runner to the support tool and to the plan's default labels and actionlint's list, since its image carries Safari 27
- Fixed the generated sentence of an argued rule and the support tool's README, which named the `by` key where the model reads `rests_on`
- Fixed an argued verdict that swaps a browser being engine-checked when no range names the other's engine, which failed Firefox on Android against desktop Firefox
- Fixed a row's class depending on the order of `rows`: the base is now the row on the first runner in `runners`, so reordering the list changes no class
- Fixed the label sync's header and README row, which named a label table that a package no longer holds

## 11.0.3

- Fixed the failure watches defaulting `workflows` to `Full Test` (and `CI,Full Test`), names 11.0.0 removed, so a caller that relied on the default read nothing; the input is required, with no default → name your workflows in each caller, for example `workflows: Checks`
- Fixed the workflow lint passing a `workflow_run` or a failure watch's `workflows:` name that no workflow file of the repository has; it refuses each such name and names its file
- Fixed the failure watches skipping a workflow name that no workflow has; the run now fails, naming the name and the workflows the repository has

## 11.0.2

- Fixed the label sync, which read whuppi/ci's label tables (`tool/labels.json`, `tool/labels_kinds.json`) from the repository it syncs, so a package that holds no copy of them failed; it reads them from ci's tree, and only `.github/labels.extra.json` from the repository. A package changes nothing beyond the pin

## 11.0.1

- Added `bash tool/ci_tool.sh --root`, which prints the absolute path of the tree the package's tools run from, fetched first as a tool run fetches it, for a Dart tool or a program a test config names on PATH
- Fixed the platform gate, both web gates and the pana upgrade check finding the tree's folder in place of the package's own, so a package's run read the wrong pin or stopped at a missing pubspec — nothing changes for a package beyond pinning 11.0.1
- Fixed the changelog shape check reading whuppi/ci's CHANGELOG.md instead of the package's, so a package's bullets were never checked
- Fixed the workflow lint asking a job that calls a reusable workflow of another repository for a runs-on, so a package's pull-request gate failed the lint
- Fixed the support tool reading tool/row_keys.txt from the package folder, so a package needed a copy of whuppi/ci's row keys; the file is now read from the tool's own tree
- Fixed the support lock script finding its pins helper, download script and support tool in the package folder, so a package needed copies of them; they are now read from the tool's own tree
- Fixed the support lock reading its default native-symbols table from the package folder, so a package needed a copy of whuppi/ci's table; the table is now read from the tool's own tree

## 11.0.0

- **Breaking:** the support model keys `label`, `walk_label` and `label_base` are `title`, `walk_title` and `title_base` → rename each key in `tool/support.yaml`
- **Breaking:** a rule's `proof` key is `verdict`, its `by` key is `rests_on`, and its verdict values `run` and `impossible` are `tested` and `untestable` → rename the keys and values in `tool/support.yaml`; `argued-no-by` is `argued-no-rests-on`
- **Breaking:** a check's `kind` is `group`, `slow` is `slowdown`, `timeout` is `timeout_minutes`, `inner_limit` is `inner_limit_seconds`, `in_check` is `not_in_check`, and `needs` is `extra_calls` → rename each key in `tool/support.yaml`; the make argument `SLOW=` is `SLOWDOWN=`
- **Breaking:** the row class `pair-wise` is `pairwise`, and its label `test-pair-wise` is `test-pairwise` → relabel the pull request; `artefacts` is `artifacts`
- **Breaking:** `actions/make-target` is `actions/row`, `actions/setup` is `actions/row-setup`, `actions/run` is `actions/row-run`, `actions/run-classes` is `actions/plan`, `actions/judge-needs` is `actions/gate`, and `actions/capabilities/prebuilt` is `actions/capabilities/artifact-cache` → change every `uses:` ref; the row key `prebuilt` is `artifact-cache`, and its inputs `prebuilt-*` are `artifact-cache-*`
- **Breaking:** the tool folder `.whuppi-ci/` is `.ci-tool/` → change `.gitignore` and every `bash .whuppi-ci/tool/...` call
- **Breaking:** a job of a workflow named `run: <what>` is `plan: <what>` → rename the job names that the lint of your workflows reads
- **Breaking:** the jobs `classes` and `pick-runners` are one job `plan` (`actions/plan`), which outputs `jobs`, the sorted ids of the table jobs the run takes, and `unread`; a generated rows job's `if` asks only `contains(fromJSON(needs.plan.outputs.jobs), '<job id>')` and the result of the job it waits for → name `plan` in `needs`, replace each `classes` and `pick-runners` need and output with it, and read a runner as `fromJSON(needs.plan.outputs.runners)[<hosted label>]`
- **Breaking:** `actions/resolve-runners` is `actions/plan`, which outputs its `runners` and `own`; its hosted-labels input `labels` is `runner-labels` → change `uses: whuppi/ci/actions/resolve-runners@<version>` to `actions/plan@<version>`, rename `labels:` to `runner-labels:`, and read `runners` from the step or job that runs `actions/plan`
- **Breaking:** `actions/gate` takes `jobs: ${{ needs.plan.outputs.jobs }}` and no longer `classes:`, and it judges every job the gate needs: a job the plan lists must succeed, a job the plan does not list must be skipped, and a job with no table entry (a static job) must succeed, so a skipped static job now fails the gate → replace `classes: ${{ needs.classes.outputs.classes }}` with `jobs: ${{ needs.plan.outputs.jobs }}`, and make the gate need `plan`
- **Breaking:** a job that takes a machine in a workflow with a gate job must be a plan, static or gate job, or a generated row between the `# support:begin rows` and `# support:end rows` markers, so a hand-written machine job named `capability: <what>` is refused → make the check a row of the support model in `tool/support.yaml`; a check that runs no capability and no row may be named `static: <what>` instead
- **Breaking:** the rows of a support model are whole jobs written by `make support-write` between `# support:begin rows` and `# support:end rows` at the left margin, not matrix blocks → delete the typed rows jobs and the `matrix-*` marker lines, add the two `rows` marker lines, and add `# support:begin gate-needs` and `# support:end gate-needs` inside the gate job
- **Breaking:** a support model names its lock with a `lock:` key, and has no default path → add `lock: tool/support.lock.json` to `tool/support.yaml` when the model has ranges, seams or extra calls
- **Breaking:** the steps of every rows job are a file the model names with `row_steps:` → move the steps of your rows jobs into that file, and add `row_steps: <file>` to `tool/support.yaml`
- **Breaking:** `self-check.yml` and `self-pr-checks.yml` are one `checks.yml`, with one `plan:` job, the static jobs, the generated rows and `gate: Checks`, which needs every other job, the reusable `pr-checks.yml` among them → replace the two workflows with `checks.yml`, and apply a ruleset that requires `gate: Checks` only (`tool/ci/print_ruleset.sh`)
- **Breaking:** a check's `permissions` and `staged` factor are in the model: the registry round trip (`.github/actions/registry-round-trip`) and the CocoaPods pair are the `registry-cache` and `pods-cache` checks, and `pods_example.sh wiped` is `build` → delete the composite and the hand-written jobs, and name the checks in `tool/support.yaml`
- **Breaking:** `make test-support-browser` is `make check-support-browser`, a row of the chrome capability → name the row in `tool/support.yaml`, and drop the Chrome step of a static job
- **Breaking:** the review rule is `.github/reviews.yml` (`approvals`, `code_owners`, `dismiss_stale`) and the ruleset's bypass is the repository admin role, not classic branch protection's `enforce_admins` → add `.github/reviews.yml` with the counts your branch protection has, and apply the ruleset that `tool/ci/print_ruleset.sh` prints, from the new tree
- Changed the capability verdict reads the check names in `tool/support.yaml`: a capability no check names fails it, and `tool/ci/unproven_capabilities.txt` lists only the excused ones
- Changed an edited pull request (a title or body change) takes no row class, so only the static checks run on it
- Added `ci=` and `org=` keys to `secrets.config`, declaring the secrets a workflow reads per environment and the organisation's secrets, visible to every repository
- Changed ci keeps its own secrets with `tool/secrets`, declared in `ci.secrets` and `org.secrets`, in place of `deploy/.deploy/secrets.sh`
- Changed the GitHub store reads a repository environment before it sets a secret in it, and creates the environment only when it is missing, so an existing environment's protection rules are never rewritten
- Added `permissions` on a check: the GITHUB_TOKEN scopes its rows' jobs hold, each rows job with a write scope skipped on a pull request from a fork
- Added the plan table `tool/support.plan.json`, which `actions/plan` reads, written by `make support-write`
- Added `tool/support_matrix/support.sh`, the one way to run the support tool from a package: `bash tool/ci_tool.sh tool/support_matrix/support.sh check`
- Added the `plan` command, which prints the plan table without writing it
- Added `non_fast_forward` and `deletion` to the ruleset `tool/ci/print_ruleset.sh` prints, on every branch it names, and `tool/ci/check_required_checks.sh` fails a branch whose active rules lack either
- Fixed the support document's banner, which names a lock only when the model has one
- Added `staged: true` on a factor that lists its values: one row per value, in order, each on a fresh machine, each stage its own rows job that waits for the stage before it; the factor must be the last and have an `arg`

## 10.0.0

- **Breaking:** `actions/judge-needs` judges the run's row classes, so it needs a `classes:` input and fails a gate that does not need the `classes` job → pass `classes: ${{ needs.classes.outputs.classes }}` beside `needs: ${{ toJSON(needs) }}`, and need the `classes` job
- **Breaking:** `pr-checks.yml` fails a repository whose target branch has no ruleset requiring the checks its tree computes → print the ruleset with `bash tool/ci/print_ruleset.sh <package root> dev prod` from a checkout of whuppi/ci at the pinned tag, then apply it with `gh api --method POST repos/OWNER/REPO/rulesets --input ruleset.json`
- **Breaking:** the `resolved` label is `fix-released`, set only after a maintainer's or a bot's comment names a stable release's version (a prerelease or a draft does not count) → run `labels.yml` to create `fix-released` and `kept-open`, then relabel each open `resolved` issue as `fix-released` and remove `resolved`
- **Breaking:** the request label `test-full` is `test-base`, which the sync renames in place and which overrides the unread skip → a package's own docs and workflows write `test-base` where they wrote `test-full`
- **Breaking:** `needs-info` and `wont-fix` are removed from the shared labels, since nothing reads them → take them off a package's open issues before the sync
- **Breaking:** `resolved` is renamed `fix-released`, and the ledger keys `ci-unattended-failure` and `ci-absorbed-failure` are renamed `ledger-unattended` and `ledger-absorbed`; the sync renames each in place → a package's docs and its own references name the new labels
- **Breaking:** every label of `tool/labels.json` and of a package's `.github/labels.extra.json` takes `kind`, `target`, `setter` and `description`, and carries no `color`, since a class's colour is computed → add the three fields and delete each `color`
- **Breaking:** a caller of triage adds `edited` to its pull-request types, so a retitle moves `bug` or `feature`, and an `issues` trigger for `labeled`, so the guard takes a label off an issue → add both to the caller's stub
- **Breaking:** an argued rule needs a `by` (`argued-no-by`) → name the run cell it rests on in `by`, or make the rule `todo` with its roadmap line
- **Breaking:** the prebuilt cache write is `prebuilt-save`, default `true`, not `cache-save` → a prebuilt row that relied on `cache-save` to stop the write sets `prebuilt-save: false`
- **Breaking:** `tool/words.tsv` has two columns, pattern and say, and `tool/words_guard.sh` takes no `--repo`: the third column (`except`, the repositories a row did not apply to) and the option went, since nothing set them → in a package's `tool/words.tsv` drop the third column of every row and any `--repo` argument of its calls, then re-stamp
- **Breaking:** the copied tools are gone, so a package no longer holds `tool/stamp.sh`, `tool/stamped-files.txt` or the copies they listed → commit `tool/ci_tool.sh` from the tag, add `.whuppi-ci/` to `.gitignore`, call each tool in the Makefile as `bash tool/ci_tool.sh <tool path>`, and delete the copied files
- **Breaking:** the changelog standard is the document `docs/CHANGELOG_STANDARD.md`, not a comment block at the top of each CHANGELOG.md → replace the comment block at the top of your CHANGELOG.md with one line under its title: `The standard for this file: https://github.com/whuppi/ci/blob/vX.Y.Z/docs/CHANGELOG_STANDARD.md`, where vX.Y.Z is the whuppi/ci version you pin
- **Breaking:** the git hooks are no longer a committed `hooks/` folder, and `make hooks` installs two hooks into `.git/hooks`, which call the tools through `tool/ci_tool.sh` → delete the committed hook folder and any `core.hooksPath` setting in your clone, then run `make hooks` once
- **Breaking:** a repository's server deploy is `tool/deploy/deploy.sh` with `deploy/deploy.config`, and a deploy refuses a server whose key is not recorded as the deploy-time secret `server.host_key` → record each server's `ssh-keyscan` key there without its host, write `deploy/deploy.config`, and delete the repository's own `deploy.sh`, `ssh-server.sh` and `check-secret-files.sh`
- **Breaking:** `tool/debug-ssh/connect.sh` takes the runner's host key line as its third argument, and it pins the connection to that line, so the job's log is the trust anchor → copy the `[bore.pub]:<port> ssh-ed25519 <key>` line the debug-ssh job prints, or pass `-` and paste it
- Added `gate: Self Check`, the one required check of this repository: it judges every job of `self-check.yml` against the run's row classes
- Added two workflow lint rules: a workflow with rows jobs has one `gate: <name>` job that always runs and needs every other job, and a workflow that calls `run-classes` has one weekly and one monthly schedule
- Changed a labeled run that is not a test request to cancel nothing in the pull request's run in progress
- Added the `Required checks` job of `pr-checks.yml`, which compares a branch's required checks with the gate jobs and the `pr-checks.yml` jobs of the tree, in both directions
- Added `tool/ci/required_checks.sh`, the names a repository's pull requests must pass, computed from its tree
- Added the `prod-branch`, `dev-branch` and `hotfix-prefix` inputs of `pr-checks.yml`, which the promotion check reads, `prod-branch` also read by `actions/run-classes`, so a renamed production branch changes both at once
- Added the grace window as two inputs, `days-before-reminder` (default 4) and `days-after-reminder` (default 3), seven days in all; every notice states it
- Added `kept-open`: a `keep open` reply leaves it on the issue until a maintainer clears it
- Added a reply on an issue the sweep closed: the same `keep open` reply reopens it
- Fixed `keep open` pulling `fix-released` when the words sat anywhere in a reply, now counted only when a line begins with them
- Fixed the close notice promising that `keep open` keeps an issue open after the sweep had closed it
- Added: a `renamed_from` renames a label in place, so it keeps its issues and pull requests, and the sync refuses two labels that rename one name
- Added: `test-sample` and the `sample` class, and a label typed by name in a script or a workflow fails the action lint
- Added: triage takes a label off where it cannot act, with one comment that says what the label is for, and `release` follows the branch pair
- Changed: `upgrade-pr` takes the table's label by `label-role`, and `resolve-runners` takes the table's hosted label when no label is named
- Added the `artefacts:` key: a shipped file's table is read, and a cell whose file no run cell loads is not covered (`by-other-artefact` for a `by` across two files)
- Added the `by-leaves-pairs` problem: an argued cell's unseen pair must include a factor its `by` swaps
- Added the `exception-unrun` problem: a detected exception whose variant no row runs
- Added the `listed:` factor key, which names the Flutter card a value must be listed in: an upstream or argued cell whose value the card does not list is `by-unlisted`
- Added the document's artefact and independent tables: the rows that load each file or its gap, and the cells each `independent` claim turns covered
- Changed the Rust host cell to the `check-rust` row, which the hand-written job used to prove; the job is removed
- Changed the `java` capability's JDK to the Microsoft Build of OpenJDK, the same version, which has builds for every runner, Windows on arm64 included
- **Changed:** `tool/ci/doc_paths_elsewhere.txt` is gone, and the doc-path rule of `tool/ci/lint_actions.sh` has no exception list: a path a doc of this repository names must exist in this repository
- **Changed:** the docs and tests of this repository name no package of the organisation; a binary-shipping package's release workflow is described by its role, not by a reference package
- Changed: the docs say how a package gets each file it carries: the git hooks and `tool/commit-types.txt` are copied by hand from the release a package pins (`docs/ARCHITECTURE.md`, `docs/UPDATING.md`, `CONTRIBUTING.md`); the release secret is set in the release environment's settings; the stamped gates and the changelog standard name the canonical file in this repository as their source
- Removed: `AGENTS.md` and its roadmap row. Its facts that apply here moved into `CONTRIBUTING.md` (the gates, the code style and the rules that fail or refuse a change); the rest was boilerplate of other repositories or repeated a doc
- Added `tool/ci_tool.sh`, the one wrapper a package commits: it fetches the tag its workflows pin into `.whuppi-ci/<ref>/` once, records the commit, and runs any tool of this repository from there
- Added `CI_TOOL_REFRESH=1`, which fetches the pinned tag again and refuses it when it now resolves to another commit, naming both
- Changed `actions/run` and the linux-vm capability set `CI_TOOL_ROOT` to the action's own tree, so a row's make target runs that tree's tools and fetches nothing
- Added `tool/ci/install_hooks.sh`, which installs a commit-message hook and a pre-commit hook into a clone's `.git/hooks`, and stops at a hook of its own or a `core.hooksPath` setting
- Added `tool/ci/check_commit_msg.sh`, the commit-message rules: a revert passes, a merge passes only from a dev or hotfix branch, and any other title is checked by `check_title.sh`
- Added `tool/ci/check_tracked.sh`, which fails when a repository tracks a file its `.gitignore` ignores or a secret-like file (a key, a `.env` other than the templates, a token file); it runs as the `Tracked files` job of `pr-checks.yml` and, with `--staged`, in the pre-commit hook
- Added `docs/CHANGELOG_STANDARD.md`, the changelog standard as one document, which a package links at the whuppi/ci version it pins
- Added `tool/secrets/secrets.sh`, one secrets tool for every repository: it checks, sets, uploads, materialises and compares the declared secrets between a vault and a CI store, through replaceable adapters
- Added the vault adapters `local-file` and `bitwarden`, the store adapter `github`, and `docs/SECRETS.md`, which holds the declaration format and the adapter contract
- Added the drift finding `store-older`, for a store copy older than its vault entry, where the vault reports a time
- Added `tool/deploy/dns/porkbun.sh`, a DNS adapter with the contract `<adapter> upsert <name> <type> <value>`, which a deploy runs for `DNS=porkbun` or for the adapter path the repository names
- A deploy connects with `StrictHostKeyChecking=yes` against the recorded key, where it used to disable host checking
- `actions/debug-ssh` prints its connect command pinned to the runner's host key, where it used to print a command that turned host verification off
- `actions/capabilities/linux-vm` installs the guest's host key before the guest boots, so no first connection accepts an unknown key
- `tool/ci/lint_actions.sh` refuses every option that turns host verification off, in any form, anywhere in the tree

## 9.0.3

- Fixed a package's static checks losing the files they read — a static check's quick line carries `unread: keep`, and `actions/setup` deletes the unread files only for a row whose `unread` is `drop`, the default

## 9.0.2

- Fixed a quick check with `inner_limit` running without `SLOW` and without the extra minutes a row gets — its line takes the first runner's `slow`, and a first runner with none is `no-slow`

## 9.0.1

- Fixed the stamped support tool not compiling in a package (`unread.dart` was not stamped) — the stamp test now also follows the tool's `package:support_matrix/` imports

## 9.0.0

- **Breaking:** tool/platforms_gate.sh reads the claimed platforms from the pubspec's platforms: block and checks them against pana's inference from a copy without it → declare platforms: in pubspec.yaml and remove EXPECTED_PLATFORMS from the Makefile's platforms target
- **Breaking:** tool/support.yaml's paths: sets are gone, and rows no longer skip by path → remove paths: from the model and the paths-filter job from the package's ci.yml; name the files no row reads in unread:
- Fixed a hold line the release gate could not read releasing its heading — a hold may give its reason as `<!-- release: hold: <reason> -->`, and the changelog shape check refuses any other line that opens with `<!-- release:`
- Added path dependencies in the gate's copy, so a package with path overrides needs no edited copy
- Added tool/ci/wait_lib.sh to the stamped files, so a stamped script ends a command at its limit the same way
- Added unread: files no row reads are deleted from every row's copy before it runs, so a row that reads one fails, and a pull request that changes only them gives rows no machine ([#125](https://github.com/whuppi/ci/issues/125))

## 8.1.0

- Added `slow` on a runner and on a factor value: how many times slower than a desk its rows run, multiplied along a row's cell and passed to a check's target as `SLOW=<n>`
- Added `inner_limit` on a check: the longest single wait its own guards allow at a desk, so a row's timeout gains one full expiry of that bound times `slow`
- Added `hung` on a check: a make target that `actions/run` runs once after a row's target is ended at its limit, to name what never finished
- Added `no-slow`: a check with `inner_limit` on a runner that states no `slow` is a problem

## 8.0.3

- Fixed the stamped support tool not compiling in a package (`tables.dart` imports `script_limits.dart`, which was not stamped) — the file is in `tool/stamped-files.txt`, the list names no file twice, and a test refuses a stamped Dart file whose import is not stamped

## 8.0.2

- Fixed a capability's results never reaching the make target on a Windows runner (a floor row stopped at "SDK=floor needs FVM_FLOOR_DART") — `write_result` reads the capability's folder from a path with backslashes too

## 8.0.1

- Fixed the label sync failing with HTTP 422 on a description over GitHub's 100 characters — the sync refuses such a label before any call, naming it

## 8.0.0

Breaking: every check and every job states its time, a hung row ends as a named failure, and the override variables of the time limits are renamed. The steps are the lines with an arrow.

- **Breaking:** a check of `tool/support.yaml` that is not local needs `timeout` (minutes), and a job that holds a generated block reads `timeout-minutes: ${{ matrix.timeout }}` (`no-timeout-key`) → add `timeout` to each check, then `make support-write`
- **Breaking:** `tool/lint_workflows.sh` refuses a job with steps and no `timeout-minutes` → add the line to each hand-written job
- **Breaking:** `actions/run` ends the row's make target at its `timeout`, less what setup used and a reserve, on the runner, in the emulator and in `linux-vm`, as a failed step "row make <target> … did not end in N seconds"; a row without `timeout` is refused → a hand-typed row carries `timeout`
- **Breaking:** a walking `values_from` names its per-value limits (`walk_limits: { file, each }`), and the support tool computes the row's timeout from them and the number of values; above the runner's ceiling it is `timeout-over-ceiling` → add `walk_limits` to a walking factor
- **Breaking:** the iOS simulator's limits are `IOS_SIMULATOR_COMMAND_LIMIT`, `_INSTALL_LIMIT`, `_LAUNCH_LIMIT` and `_LAUNCH_PAUSE` (were `IOS_SIMULATOR_LIMIT`, `_LIMIT_LONG`, `IOS_LAUNCH_BOUND`, `IOS_LAUNCH_POLL`) → a workflow or Makefile that sets one uses the new name
- **Breaking:** the Android emulator's limits end in `_LIMIT` or `_PAUSE` (`ANDROID_EMULATOR_BOOT_LIMIT` was `_BOOT_SECONDS`, likewise `SETTLE`, `ADB`, `FIREFOX`; `_SERVICE_LIMIT` was `_SERVICE_TRIES`; `_WATCHDOG_PAUSE` was `_WATCHDOG_TICK`) → a workflow or Makefile that sets one uses the new name
- **Breaking:** `GRADLE_CACHE_STOP_LIMIT`, `SAFARI_ANSWER_LIMIT`, `DEBUG_SSH_PORT_LIMIT`, `DEBUG_SSH_HOLD_PAUSE`, `LINUX_VM_SSH_LIMIT`, `LINUX_VM_SSH_PAUSE` and `WEB_DRIVER_LIMIT` replace `GRADLE_CACHE_WAIT_SECONDS`, `SAFARI_TRIES`, `DEBUG_SSH_WAIT_TRIES`, `DEBUG_SSH_HOLD_POLL`, `LINUX_VM_SSH_WAIT`, `LINUX_VM_SSH_INTERVAL` and `WEB_DRIVER_WAIT`, each in seconds → use the new name
- **Breaking:** `tool/lint_shell.sh` refuses a `curl` without `--max-time` → add one to each fetch; `bash tool/stamp.sh` brings the stamped tools that already have it
- Every script declares its time limits once, in a block at its top, and `tool/ci/lint_actions.sh` refuses a limit outside it, a name declared twice or never read, a limit no test lets expire, and an end of a command other than `bounded`
- `wait_until` in `tool/ci/wait_lib.sh` repeats a look until it succeeds, until the look says stop, or until its limit, with one error line on expiry
- `walk_values` takes each value's limit and its removal's limit as two required arguments (`WALK_VALUE_LIMIT` is gone), so a removal that hangs is recorded and the walk goes on
- A job that passed its `timeout-minutes` reports `cancelled`; the retry and both failure ledgers read its annotation and count it as a failure "timed out at its limit"
- `tool/ci/timeout_report.sh`, run weekly by `absorbed-failures.yml`, prints each job's limit beside its slowest successful run, sorted by their ratio, and judges nothing

## 7.0.1

- Fixed a push that brings back a released heading starting a release of it again — the release gate skips every heading whose version is already a tag
- Fixed the daily pin upgrade proposing Cargo's version as Rust's (`RUST_VERSION="0.101.0"`) — it reads Rust's own entry, and no version watcher writes a version lower than its pin
- Fixed a watchdog's log copy that a leftover process holding its pipe could keep open forever — the log is followed from its file and the copy ends at the file's end

## 7.0.0

**Breaking:** a browser range no longer takes its words from Flutter's card; three model keys change; the Mac runner's names change and `--org` is required; two inputs that named a person default to empty; two make-target names change; a full test gates whole jobs on the run's classes, so one action, the matrix blocks and two dispatch inputs change with it; pr-checks lints a package's workflows. The steps are the first three lines and the lines with an arrow.

- **Action:** on the Mac, `off`, `clean`, `tart rename` `whuppi-base` to `mac-runner-base` and `whuppi-runner` to `mac-runner`, move `~/.whuppi-mac-runner` to `~/.mac-runner`, copy Softnet and its sudoers line to `/usr/local/mac-runner/bin` (was `/usr/local/whuppi/bin`), add `--org <org>` (no default) to the service, start it again; the label `whuppi-vm` is `mac-vm` and the job machines `whuppi-job-*` are `mac-job-*`
- **Breaking:** the walk of one machine's values is one script, `walk_values` with `bounded` in `tool/ci/capability_lib.sh`: one log group per value, a time limit per value only when `WALK_VALUE_LIMIT` is set, a failure does not stop the walk, one error line names the value, the results table gives the free disk after each value, and exit 1 when any value failed → nothing
- **Breaking:** self-check's iOS work walks one major of `runtimes.txt` per row, one machine at a time, instead of parts: `check-ios-parts`, `PART` and `list_parts.sh` are gone, `check-ios-runtimes` has no typed timeout, and the table's `part` column is `major` beside a `# columns:` line, every line pair-wise → a package with its own part rows copies the Makefile's `check-ios-runtimes`
- **Breaking:** this repository's workflows and actions are linted by `pr-checks.yml` through `tool/lint_workflows.sh`, which refuses logic in a `run:` block, a job with steps whose name is not `<kind>: <what>`, a row typed outside a generated block, and a job that gates on its own first steps → move the logic into a script, rename hand-written jobs to `<kind>: <what>`, and write hand-written rows into `tool/support.yaml` and run `make support-write`
- **Breaking:** a gate job is `uses: whuppi/ci/actions/judge-needs` with `needs: ${{ toJSON(needs) }}`, and a required check named by a job changes with the job's name → replace a gate's `if` chain with `judge-needs`, and update branch protection to the new check names
- **Breaking:** the support tool's runner-label table moved from `lib/src/runner_labels.dart` to the data file `tool/support_matrix/data/runner_labels.txt`, which the tool and the action lint both read, and the generic-code rule of `tool/ci/lint_actions.sh` keeps capability and system names out of generic code (the support tool's `lib` and `bin`, `capability_lib.sh`, `lint_actions.sh` past its own list line, `retry_run.sh`, `lint_workflows.sh`) → run `bash tool/stamp.sh` to re-stamp the support tool with its data file
- **Breaking:** `actions/matrix-filter` is gone; `actions/run-classes` answers once which row classes a run takes part in, as a JSON array in `classes`: a weekly schedule and a plain pull request take base and portability, a manual run, a monthly schedule and a pull request to the production branch take all four, and the labels `test-pair-wise`, `test-ahead` and `test-all` add theirs → a package's Full Test runs the action in its own job, gated on the event, the schedule and the labels
- **Breaking:** each rows job takes `if: contains(fromJSON(needs.classes.outputs.classes), '<class>')` with the classes job in its `needs`, and the per-row gate step and every `steps.<gate>.outputs` condition are dropped → remove them from a package's rows jobs
- **Breaking:** the generated matrix is one block per row class: `matrix-base`, `matrix-portability`, `matrix-pair-wise` and `matrix-ahead`; a block for a class with no rows, or no block for a class that has rows, is a `bad-matrix-block` problem → a package runs `make support-write`, puts each block in a rows job of its own, and has the rarer-class jobs wait on the base job (`if: always() && …`)
- **Breaking:** runner labels hold one vocabulary and a row's class mark is the class's own name: `ubuntu-x64`, `ubuntu-arm64`, `macos-arm64`, `windows-x64`, and ` [portability]`, ` [pair-wise]` where `[P]` and `[pairs]` stood → a package's model gives a known runner its standard label (`runner-label`, `duplicate-runner-label`), then `make support-write` rewrites the blocks
- **Breaking:** the mounted folder of the `fat-volume` capability reaches the target as `FAT_VOLUME_PATH`, the name of its own result, and `actions/setup` writes no name that is not a result → a package that reads `FAT_VOLUME` reads `FAT_VOLUME_PATH`
- **Breaking:** `pods-cache` takes `target: ios` (the default) or `macos`, caches `example/<target>/Pods`, and keys on that folder's `Podfile.lock`, which `pods_cache.sh` refuses to miss → commit `example/ios/Podfile.lock` (Flutter ignores `Pods/`, never the lock)
- **Breaking:** a manual Full Test run takes no `filter` and no `portability` dispatch input: the name filter and the portability toggle die with `matrix-filter`, and every base and portability row runs on every pull request → a package drops the two inputs from its Full Test's `workflow_dispatch` and the `with:` entries that feed them; to widen a pull request's rows it adds a `test-` label, as before
- Each iOS walk lists the folders of each root in `reclaim_roots.txt` before an install, then after the delete removes each new one as root, checks it is gone, and keeps what was there before, so the disk comes back between the versions of a walk
- A model marks a runner `scarce` with one line stating why and its source, and a walk row is generated into a `matrix-<class>-one-at-a-time` block beside the class's own, whatever its runner
- The job that carries a walk row holds `strategy.max-parallel: 1`, so one machine works at a time through a walk, gated like the class's job; the other rows of a scarce runner stay in their class's own job, and `bad-matrix-block` knows the new blocks
- `tool/lint_workflows.sh` keeps `max-parallel` to those jobs and to the value 1 → nothing for a package with no walk row; a package that copies this repository's self-check adds the jobs with their marker lines
- A `values_from` table takes `walk_by: <column>`, which makes a `*` row on a scarce runner one row per value of that column: the row sits on every cell of its walk, hands the walk's values to the check through the factor's own `arg` comma-joined, and is titled by `walk_label`
- `each: "<why>"` keeps the values one machine each, `walk_why: "<why>"` justifies a walk where no runner is marked scarce, and the rest is refused (`scarce-unwalked`, `walk-not-scarce`, `walk-gap`, `walk-mixed-class`, `bad-table` for the walk column)
- A check's `timeout` is optional: a row of a check that states none carries no `timeout:` key, and its job runs under the platform's own default
- A range's floor is computed from the calls the package makes: given `tracks` and `arch` alone, it is the greatest first version among the unexcepted calls of the seam folders, and the README says `<floor> and newer`
- A maker's phrase `Latest N` names no floor and is refused (`bad-phrase`) → a browser range that named a card (`{ flutter: Chrome, tracks: bcd/chrome }`) becomes `{ tracks: bcd/chrome, arch: JavaScript }`; run `lock`, then `write`
- `floor` on a range is only for a computed range, with a `why` beside it, and only raises: a floor the calls already need is `stale-floor`, and a computed range with no versioned call is `no-floor`. `floor-twice` and the words `, and never below N` are gone → delete `floor` from a `flutter` or `stated` range
- The README block has three columns, and the document's table of supported versions loses `May also run from`: the oldest version the calls allow is the floor itself now → run `write`
- `needs` in a model names a call the compiled program makes that no scan of the seam folders sees, by its compat-data path and a reason, and counts toward a range's floor like a scanned call; Dart 3.11 to 3.14's JavaScript calls `Array.prototype.at` where an async function rethrows, which a Chrome before 92 cannot run
- A value's `capabilities` may be chosen by another factor (`{ by: browser, of: { chrome: { chrome: "{floor}" }, ... } }`), and a specific text refines `true` for one row key, so a floor value can ask for `chrome: 92` where the browser's value asks for `chrome: true`
- A factor the row chooses may name several base choices (`bases: [chrome, firefox]`): a row on one of them is not off base in that factor, so the floor row of a second browser is a base row and runs on every pull request
- The chrome capability installs a floor older than Chrome for Testing (115) from the Chromium snapshots, pinned by position and hashes for Linux, macOS arm64 and Windows x64; a Chrome before 112 gets a launcher that opens a debugging port, and `shared_pins.sh floors` asks the snapshot address
- A row can ask for the package's floor SDK: `fvm-floor: true` makes the fvm capability also install the Flutter version the package pins as `FLUTTER_FLOOR_VERSION` in its own `tool/versions.env`. `FVM_FLOOR_DART` and `FVM_FLOOR_FLUTTER` in the make target's environment name its programs, and the SDK cache key gains the floor version. Inside `linux-vm`, the guest installs and runs the floor SDK
- A Rust row inside `linux-vm` installs the caller's pinned `RUST_VERSION` with a hash-verified rustup-init. Cargo cache keys are ignored and the row builds from nothing, so its artifact links against the machine's glibc
- An exFAT row inside the Ubuntu 20.04 machine uses `exfat-fuse` and `exfat-utils` when its 5.4 kernel has neither the exFAT module nor a filesystem entry
- fvm installs on a Linux arm64 runner: `FVM_SHA256_LINUX_ARM64` is pinned and the daily upgrade moves it; `resolve-runners` takes `ubuntu-24.04-arm` by default
- `tool/sdk_floor.sh` (stamped) finds a package's real SDK floor: it steps down through Dart's stable releases, runs the command it is given with each in a copy of the package whose lower bound is moved, and names the oldest that passes and the first that fails with its output
- `tool/phone_browser.sh` (stamped) runs a suite of `dart test` in the browser of a phone: a package names it as the program of a platform in `dart_test.yaml`, and it opens the test program's page in Safari of the booted iOS simulator
- This repository's own rows gain the two browser floors (Chrome 92, Firefox 126) in place of the hand-written Firefox job, the floor SDK on three systems, a row on Linux arm64, and the phone browser on the newest iOS runtime and on 15.4
- The two macOS CocoaPods jobs of this repository's self-check run their example app through `tool/ci/pods_example.sh`; when that build fails, the job prints `pod install --verbose`'s own error in a group, since Flutter's build hides it
- `tool/phone_browser.sh` has the phones `android-chrome` and `android-firefox`: the page opens by an intent, its port is forwarded with `adb reverse`, and Chrome's first-run screen is switched off by its flag file
- The `android-emulator` capability takes an image tag (`android-emulator-image: google_apis`, the image that carries Chrome) and installs a pinned Firefox for Android with `android-emulator-firefox: true`, whose `FIREFOX_ANDROID_VERSION` and two hashes the daily upgrade moves; a row that writes no test report says `android-emulator-reconcile: false`
- The Firefox a row installs never updates itself (`DisableAppUpdate` in its policy file), so a floor row runs the browser it names
- A browser range may name its engine (`engine_of: chrome`): its floor comes from its own calls, `check` proves from the lock's compat data that the floor's release is that engine at a version no older than the named range's floor, and Edge, Opera or Samsung Internet then needs no row of its own (`engine-unknown`, `engine-differs`, `engine-below-rows`)
- `triage.yml`'s `assignee` and `auto-close.yml`'s `maintainers-mention` default to empty, and empty assigns and mentions no one → a caller that wants either passes it (this repository passes its `assignee` from the organization variable `DEFAULT_ASSIGNEE`)
- The privileged jobs of `labels.yml`, `triage.yml`, `retry.yml`, `cache-cleanup.yml` and `registry-cache-prune.yml` run in any repository that is not a fork (`github.event.repository.fork != true`), not only in whuppi's; `self-release.yml` and `self-upgrade.yml` name this repository itself
- `tool/stamp.sh` (stamped, and it stamps itself) copies the files of `tool/stamped-files.txt` from the release tag a package's workflows pin: two different refs stop it, `main` is refused unless `STAMP_REF` names it, the executable bit is kept, and `--check` prints what drifted and copies nothing. The first time: `STAMP_REF=<tag> bash <checkout>/tool/stamp.sh`
- No workflow holds logic: every `run:` block is a short call of a script in `tool/ci/` with its test, and `tool/lint_workflows.sh` reads every workflow. `upgrade-check.yml` makes each of its pull requests through `actions/upgrade-pr`. The title check of `pr-checks.yml` is `tool/ci/check_title.sh`, which takes a workspace's own `tool/commit-types.txt` first
- This repository's pull requests run `pr-checks.yml` (`self-pr-checks.yml`), with the pull request's own scripts; the two jobs of `self-check.yml` that repeated it are gone
- On Windows no launcher can add the debugging port that a Chrome before 112 needs, so a package whose suite runs such a floor there passes `--remote-debugging-port=0` in its `dart_test.yaml`
- Inside `linux-vm` a row may ask for the floor SDK and the floor Chrome
- A capability's results reach its make target: `write_result` appends one `export <FOLDER>_<KEY>` line per result to the run's env file (`IOS_SIMULATOR_UDID`, `RUST_CACHE_HIT`), which `actions/run` sources → nothing to do; a check may read a result by name instead of a step output
- `rust` answers `cache-hit` and names its settings file `env-file`; `prebuilt` answers through its build step; `android-emulator` names the level and image it chose, and the runner image's version became `runner-image` so the emulator's keeps `ANDROID_EMULATOR_VERSION`
- A row names the pods-cache target with `pods-cache-target: macos` (default `ios`)
- `android-emulator/boot_levels.sh` is gone: self-check boots each level in a row of its own
- A row of a model may state `class: pair-wise` or `class: portability` to place it in a rarer run than it computes to; a commoner one, or the one it has, is `bad-row-class` → nothing for a model that names no class
- Self-check's rows run in one job per class, gated whole on the `run-classes` answer so a row outside the run never gets a machine; the Android levels, the newest iOS runtime with the image's base runtime, and one row per walk of iOS runtimes replace three hand-written jobs and the job that read their tables → nothing for a package
- The emulator's AVD is made by the Command-line Tools `tool/versions.env` pins (`ANDROID_CMDLINE_TOOLS_VERSION`, moved by the daily upgrade), installed when the runner lacks them, and an AVD that names no API level (`target=android-0`) is refused before it boots
- A phone on an image a row names gets 4 GB of user data, room for a browser's APK; a step on the phone that fails prints the phone's crash log
- `upgrade-pr` makes its branch anew from the base every day and pushes it with force, and closes its open pull request when the base already has everything it brought
- A factor may read its values from a table: `values_from` names the file and maps its columns (a `# columns:` header line; value, label, class, capabilities; a `runner` column filters the lines), and a row's cell may end in `*` for one row per line (`bad-table`)
- `label_base: true` names a factor's base choice in row names, and a `values_from` factor always names its values: the iPhone row reads `Phone browser Safari on an iPhone (macos-arm64)`, the first Android level `Android emulator API 21`
- `check` keeps names readable: `bad-label`, `duplicate-value-label`, `bad-kind`, `long-name`
- `check-ios-simulator` boots the newest runtime alone; iOS 15.5 joined the pair-wise rows
- The ledger of absorbed failures reads every attempt but the last, and lists a job GitHub cancelled before it had a machine as "never got a machine"
- Self-check's quick checks are gone: every base row runs on every pull request, so a quick check only ran the same check a second time on the same image
- An install of Ubuntu packages goes on when the index of a source fails that the packages do not come from (a vendor's repository on the runner that answers 403); before, any failed index ended the attempt
- `retry.yml` decides by the Actions API, not the event alone: a run whose jobs GitHub cancelled before their first step ("not acquired by Runner of type hosted") re-runs those jobs up to four attempts on any runner, a real failure once, and never a run a person cancelled or a newer push superseded; `tool/ci/retry_run.sh` holds the reading
- A job name of this repository says its runner by its label (`ubuntu-x64`, `ubuntu-arm64`, `macos-arm64`, `windows-x64`), hand-written jobs included, and `tool/lint_workflows.sh` refuses a runner word that is not a label → a status check that named an old hand-written job reads the new name, e.g. `capability: Rust and prebuilt (ubuntu-x64)`
- Self-check now asks for a machine only for rows it runs: base and portability on every pull request and the weekly run, pair-wise with its label, the monthly run and a manual run, and the rarer-class jobs wait on `rows-base`, which a failed base stops. `tool/lint_workflows.sh` refuses a job that decides whether it runs after its first two steps
- A `judge-needs` action (`actions/judge-needs`) fails a gate job when a job it needs failed or was cancelled, naming each one, and passes when each succeeded or was skipped → nothing for a package with no gate job; a gate job takes `uses: whuppi/ci/actions/judge-needs` with `needs: ${{ toJSON(needs) }}`

## 6.1.0

- The table of system symbols has five more: `CreateFileW` and `ReadFile` on Windows, and the three names a C library gives the address of `errno` (`__error` on Apple's systems, `__errno` on Android, `__errno_location` in glibc). Each value has its page and the quoted words, like the others
- `lock` no longer stops on a plain object member the browser returns, such as `IDBDatabaseInfo.name` of `indexedDB.databases()`: the member is written to the lock with a note and no version, and the call that returns it carries the version. Before, it was `no-data`, so a package reading such a member could write no lock
- A release moves the README's link to `docs/SUPPORT.md` to the tag it cuts. The support tool writes that link from the pubspec's version (`doc_link`), and a package whose pubspec holds a placeholder between releases got a released README whose link named the placeholder's tag, a page that does not exist. `tool/ci/stamp_doc_link.sh` changes the link where `release.sh` changes the version
- The table has a fifth system, `linux`: its number is the glibc version that exports the symbol, and the seven POSIX calls have it. A range checks its calls against it with `tracks: native/linux` and states its floor as a glibc version → nothing to do for a package whose model tracks no `native/linux`

## 6.0.0

**Breaking:** the test labels have new names, the labels file moves, and the support tool has a new folder. The steps are the first three lines.

- One family of labels runs a pull request's rows, each working by itself: `test-full` (every row of the supported range), `test-pair-wise` (the full list and the pair-wise rows), `test-ahead` (the full list and the rows ahead of the range) and `test-all` (every row of every class)
- `ready-to-test` is `test-full`; `rows-pair-wise`, `rows-ahead` and `rows-all` are the other three, and each starts a package's Full Test → `if: github.event.action == 'labeled' && startsWith(github.event.label.name, 'test-')`
- Before, a `rows-` label only changed a run that `ready-to-test` had started, so one alone ran nothing; `triage.yml` takes all four off when new commits are pushed
- `tool/labels.json` is a stamped file: the labels every repository carries, the four test labels and the labels of the automations among them. `labels.yml` syncs a repository to it → a package deletes its `.github/labels.json`; a label of its own domain goes into `.github/labels.extra.json`, in the same form, and a name in both is the package's
- The support tool is a Dart package under `tool/support_matrix/`: `bin/support_matrix.dart` (was `tool/support/support_gate.dart`), `bin/scan.dart`, `lib/src/`, `data/`, `test/` → a Makefile runs `dart run tool/support_matrix/bin/support_matrix.dart check`, after `dart pub get --directory=tool/support_matrix`. `tool/support.yaml`, `tool/support.lock.json` and `docs/SUPPORT.md` keep their names
- A package's format step must leave `tool/support_matrix/` alone: the files are stamped and keep the format of their source, so `dart format tool` makes every copy differ from its release
- This repository syncs its own labels (`self-labels.yml`) and labels its own pull requests and takes the test labels off on a push (`self-triage.yml`), through the workflows a package uses

## 5.0.0

Breaking: one capability has a new name. The steps are the first line.

- `capabilities/oci-cache` is `capabilities/registry-cache`, named for what it is: a cache kept in a container registry → a workflow changes `uses: whuppi/ci/actions/capabilities/oci-cache@…` to `…/registry-cache@…`, and a caller of the reusable workflow `oci-cache-prune.yml` calls `registry-cache-prune.yml`. What is stored, where, and every cache key are unchanged, so existing caches are still found. The override variables `OCI_CACHE_*` are `REGISTRY_CACHE_*`
- Every capability has its own check, a script beside it and a make target: `make check-firefox` asks a machine whether the pinned Firefox and geckodriver are the ones that run. A developer runs one on a machine that has the capability; a runner runs it after the capability set the machine up
- This repository has a support file of its own, `tool/support.yaml`: which check runs on which system. The rows of `self-check.yml`, its quick list and its path filters are generated from it, and `docs/SUPPORT.md` says what is proven where. A pull request runs each check it touched once on Linux; the label `ready-to-test` runs every row
- A row that asks for `headless-display` on a machine with no `xvfb-run` (macOS, Windows) fails with what to change. Before, it died with `xvfb-run: command not found`
- `tool/lint_shell.sh` (stamped) reads the files git lists, tracked or new. Before, a new script was linted only after it was added, so a local run passed where CI failed
- `capabilities/chrome` has a check that asks for Chrome for Testing by name, so the runner image's own Chrome does not pass for the pinned one
- `actions/upgrade-pr`: one pull request per kind of automatic upgrade, in two phases: `phase: prepare` finds the open pull request by its label and checks its branch out, or starts a new one; `phase: open` commits what changed and opens a draft or updates the open one, and does nothing when nothing changed
- The rule against logic in YAML (`tool/ci/lint_actions.sh`, rule 1) also reads this repository's own workflows, `self-*.yml`; a rule holds every job name of `self-check.yml` to one form, `<kind>: <what>`, the form the support tool gives a generated row
- A Self Check run that fails on its first attempt is run again once, by the `retry.yml` a package uses, so a job that GitHub drops because no hosted Mac was free does not need a person

## 4.0.0

Breaking: a consumer changes its workflows when it upgrades. The steps are the first four lines.

- **Breaking:** `make-target`, `setup` and `run` take `row` and `row-extra-keys` and no other input → a workflow that passed `make-target:`, `make-args:`, `java:` or any other input moves it into the row: `make-target:` is the key `make`, `make-args:` is `args`, every other input keeps its name as a key. `tool/row_keys.txt` is the one list of keys and holds each key's default in a second, tab-separated column
- **Breaking:** Three row keys are renamed, so a key that switches a capability on equals that capability's folder name: `free-disk` is `free-disk-space`, `emulator` is `android-emulator`, `simulator` is `ios-simulator`. A row with an old key fails the step, as every key outside `tool/row_keys.txt` does
- **Breaking:** `capabilities/rust`: the input `save-if` is `save`
- **Breaking:** `matrix-filter` takes `row` and, when `classes` is empty, decides the run's classes itself: base and portability on every run; pair-wise and ahead on a scheduled run, on a pull request to the `prod-branch` (default `prod`), and on a pull request that carries the label `rows-pair-wise`, `rows-ahead` or `rows-all` → a package adds the three labels to its `.github/labels.json` and passes `row: ${{ toJSON(matrix) }}`. It outputs `classes`, the classes the run includes
- Every action's logic is a script beside its `action.yml`, with a test that runs offline; the YAML passes inputs and calls the script. `tool/ci/capability_lib.sh` holds what the scripts share (the repository root, the root prefix, the result file). Nothing changes for a consumer
- `tool/ci/lint_actions.sh` holds this repository's rules for an action and is the third part of `make lint-actions`: no logic in YAML, a test for every script, one form for results, overrides and error lines, a row key equal to its capability's folder name, and every capability proven by a self-check job or excused with a reason
- `make lint-actions` fails on a finding of actionlint on a developer's machine. Before, a finding was printed and the target still passed there; only CI failed
- `make test-tools` finds every `*_test.sh` itself, so a new test needs no line in the Makefile
- `capabilities/chrome` and `capabilities/firefox` take `floor`, and a row's `chrome` or `firefox` may be a major version: the capability installs that floor build from the pins in the package's own `tool/versions.env` (`CHROME_FLOOR_VERSION`, `FIREFOX_FLOOR_VERSION` and their sha256 lines), each download verified. The shared pins job checks every day that each floor build can still be downloaded
- `capabilities/android-emulator` boots every API level from 21 to 37.0: `levels.txt` lists them with each level's image kind (`default` below 30, `aosp_atd` from 30), the phone has 2048 MB, the wait for a ready device asks only what every level has, no `adb` call waits without end, and an emulator that does not settle prints what the device reports
- `capabilities/android-emulator` takes `reconcile` (default `true`); `false` runs a command that is not a Flutter test run
- `capabilities/ios-simulator` takes `runtime`, and a row takes `ios-simulator-runtime`: empty for the selected Xcode's own, `newest`, or a version of `runtimes.txt` (15.2 to 26.5; macOS 15 refuses the 15.0 runtime)
- A version the machine lacks is installed: iOS 15 from Apple's public package, pinned by sha256 in `tool/versions.env`, and 16.0 and later by `xcodebuild -downloadPlatform`; the action outputs `udid` and `version`
- The daily upgrade job reports a released iOS that `runtimes.txt` lacks; `xcrun simctl runtime delete` does not give back the disk of an iOS 18 or later runtime, so a job that installs several on one machine runs out of disk after about three
- A row inside `linux-vm` may ask for `chrome`, `firefox`, `headless-display` and `fat-volume: fat`; they are installed in the guest. A key that cannot work there (`java`, `rust`, `prebuilt`, `fat-volume: exfat`, the emulator and every macOS key) fails the step with its reason
- The README's support block links to the support page at the tag of the package's own version, so the page a reader opens matches the release they installed
- `tool/words_guard.sh` also reads `description:` and `name:` lines of YAML and `::error::` strings
- Self-check proves the two phone capabilities from their tables: one Linux runner goes through `levels.txt` in turn and one Mac through `runtimes.txt`, with a time limit per version and one results table; base versions run on every pull request and every week, every version on the first of each month and on a pull request labelled `rows-pair-wise` or `rows-all`
- The floor of Safari in Flutter's table is 15.6 and Apple published no 15.6 simulator; 15.5 is the nearest runtime, and `docs/CAPABILITY_ROADMAP.md` says so

## 3.7.0

- `tool/support/` is a stamped tool: a package writes one model, `tool/support.yaml`, with the systems, versions, browsers, checks and rows it supports
- `dart tool/support/support_gate.dart check` gives every cell a verdict and fails on a cell with no verdict, a rule that matches no cell, or a generated block that differs from the model; the same tool writes `docs/SUPPORT.md`, the README's support block and the workflows' matrix blocks, and `tool/support/README.md` describes every key and command
- The support tool reads the folders a model names as seams, finds every call the package makes outside Dart (a browser API, a system symbol), and computes the lowest version that has all of them: browsers from MDN's compatibility data, systems from `tool/support/data/native_symbols.yaml`, a table in which every value carries the vendor's page and the words that prove it
- `make-target`, `setup` and `run` take `row`, a matrix row as JSON: a row key wins over the input of the same name, and a key `tool/row_keys.txt` does not list fails the step; keys a workflow keeps go in `row-extra-keys` → replace a `chrome: ${{ matrix.chrome || 'false' }}` line with the one `row` line; the single inputs still work
- `make-target` is two actions, `setup` (every capability) then `run` (the make target and the cache saves). A package that needs steps of its own between them calls the two itself. When `setup` fails, `run` does not start
- `make-target` takes `make-args` (`NAME=value` words passed to make, checked before they reach a shell) and `api-level` (the Android emulator's API level), so a row is a make target plus variables, the command a developer types
- `matrix-filter` takes the row's `class` (base, portability, pair-wise or ahead) and the run's `classes`, and skips a row whose class the run does not include. A row without a class behaves as before
- `capabilities/firefox` installs a pinned Firefox (162.0) and a pinned geckodriver (0.37.1) on Linux, macOS and Windows, each download checked against its sha256 in `tool/versions.env`. Before, it used the runner image's Firefox, whose version moved with the image. The daily pin radar bumps both. The install is `install.sh` beside the action, with a test that runs offline
- `capabilities/rust`, behind `rust: true`: the Rust toolchain of the caller's `RUST_VERSION`, one cargo target directory, and its caches, for a package that builds a native engine from vendored crates (`rust-vendor-paths` names them). Off by default
- `capabilities/prebuilt`, behind `prebuilt: true`: an artifact built from vendored source is restored from a cache keyed by that source's revisions, and built by the make targets of `prebuilt-make` when the cache did not bring it
- `capabilities/fat-volume`, behind `fat-volume: fat` or `fat-volume: exfat`: a FAT32 or exFAT volume on Linux, macOS or Windows, writable by the job's user. The make target finds its folder in `FAT_VOLUME`
- `capabilities/linux-vm`, behind `linux-vm: ubuntu-20.04` in a row: the make target runs in a pinned Ubuntu 20.04 cloud image booted under KVM on a Linux runner, with that release's kernel (5.4) and C library (glibc 2.31); the runner's Flutter SDK is copied in, `linux-packages` are installed there, and `test-results/` comes back
- A row that also asks for Java, a browser, a virtual display, an emulator, a FAT volume, Rust, a prebuilt artifact or the Gradle cache is refused with the keys named, before anything starts
- `tool/pins.sh` is a stamped file: `load_pins tool/versions.env` reads a pin as a default, and a variable that is already set wins. `platforms_gate.sh` reads its pins through it → `make platforms PANA_VERSION=<x>` now runs that version for one run
- `upgrade-check.yml` takes `pins: true`: one job raises the pins every package shares (`PANA_VERSION`, `MDN_BCD_VERSION` and `FLUTTER_PLATFORMS_REF`, each with its sha256 where it has one, when the package's `tool/versions.env` has the key), runs the package's `tool/ci/upgrade.sh apply` if it has one, and opens one draft pull request under `upgrade-pins`
- It makes the support lock and the generated files again when a shared pin moved → a consumer whose `tool/ci/upgrade.sh` only raises pana deletes that file and its own `pins` job, and grants the calling job `contents: write`, `issues: write` and `pull-requests: write`
- `tool/support/lock.sh` is a stamped file: it fetches Flutter's platforms file and MDN's compat data by the pins in `tool/versions.env`, each checked against its sha256, and writes the support lock. `tool/fetch_verified.sh` is stamped with it
- The daily radar checks that the Ubuntu image of `capabilities/linux-vm` can still be downloaded
- `resolve-runners` gives a pull request from another repository GitHub's runners only; an organization's own machine never runs it
- `tool/words_guard.sh` and `tool/words.tsv` are stamped files: the guard fails a doc or a comment that uses a word the table retired, and prints the word to write

## 3.6.1

- Windows steps no longer need `unzip`. GitHub's Windows image of 2026-12-07 no longer carries it in Git bash, so `capabilities/fvm` died at `unzip: command not found` on a machine of that image
- Archives are unpacked by `tool/ci/unpack_zip.sh <zip> <dest-dir> [member]`: `unzip` where the machine has one, Windows' own `tar.exe` when it has none. `capabilities/fvm`, `capabilities/chrome`, `capabilities/oci-cache` and `debug-ssh` call it → no change for a consumer

## 3.6.0

- `tool/web_report_check.dart` is a stamped tool: `dart tool/web_report_check.dart <report.json> <browser>` reads the JSON report of `dart test --file-reporter json:` and fails unless every suite ran in that browser and at least one test passed, printing what was skipped → a consumer's Makefile target runs it after the tests
- `tool/web_driver.sh` is a stamped tool: `web_driver.sh <chrome|firefox|safari> <port> -- <command> [args...]` starts chromedriver, geckodriver or safaridriver, waits until the port accepts a connection, runs the command, ends the driver and exits with the command's exit code. It replaces a fixed `sleep` after the driver start; `firefox` also finds geckodriver in `$GECKOWEBDRIVER` when it is not on PATH
- `capabilities/firefox` prints the geckodriver it finds, or a warning when the runner has none; a `dart test -p firefox` row needs no driver, a `flutter drive` row does

## 3.5.0

- `make-target` takes `safari: true`, and `capabilities/safari` switches Safari's remote automation on in a macOS runner, which `safaridriver` runs need (Dart's `test` from 1.33.0), prints the driver's and Safari's versions, and fails the job elsewhere → a consumer adds a macOS row with `-p safari` and `safari: true`; below `test` 1.33.0 it ends in "Timed out waiting for Safari to connect"

## 3.4.0

- `make-target` takes `firefox: true`, and `capabilities/firefox` runs the runner image's own Firefox on Linux, macOS and Windows, with the `navigator.storage.persist()` prompt answered "allow" through a policy file → a consumer adds a row that runs its web tests with `-p firefox` and sets `firefox: true`
- The Firefox is the image's, so its version moves with the image; the action prints it

## 3.3.1

- The iOS launch watchdog's header and the architecture doc name the Flutter issue it works around ([flutter/flutter#181771](https://github.com/flutter/flutter/issues/181771)) and when it may go: the tool is fixed from Flutter 3.51 on

## 3.3.0

- An iOS simulator row ends a launch that loses Flutter's VM-service line: when "Waiting for VM Service port to be available" stays the last output for 120 seconds (`IOS_LAUNCH_BOUND`), it ends the target and the app and starts the target again, up to 2 more times (`IOS_LAUNCH_RESTARTS`), and the log says so
- A run that ends by itself, with any exit code, is never started again, so a failing test or a build error is never retried
- The watchdog reads a trace line, so the row's target must run Flutter with `-v` on CI → a consumer changes nothing else: `make-target` with `simulator: true` applies it

## 3.2.0

- `mac-runner` keeps no VM while idle: `serve` asks GitHub for queued jobs that carry the machine's label (every 20 seconds where a run is active, once a minute elsewhere) and boots a VM when one is waiting, so an idle Mac holds no VM memory
- A VM is deleted only when its waiting runners are seen online and idle; before, two minutes without an answer from GitHub could delete a VM whose job was still running
- The heartbeat is written only while a slot is free and the host has room for a VM: normal memory pressure, `--keep-free-percent` (default 15) of memory still free after the VM, and CPU load under the core count; `status` prints the answer and its reason
- `serve --watch` names the repositories asked for queued jobs even without an open pull request (default `ci`)
- The Mac is kept awake only while a VM exists

## 3.1.0

- `make-target` takes `linux-packages`, a list of Ubuntu packages separated by spaces, and installs them on a Linux runner before the target runs; `capabilities/linux-packages` is the action behind it → a consumer whose Makefile installs GTK with `apt-get` on CI passes `linux-packages: ninja-build libgtk-3-dev` on its Linux desktop rows and removes that branch from the Makefile
- Every apt install of the shared actions (`linux-packages`, `headless-display`, `debug-ssh`) goes through `tool/ci/apt_install.sh`: the index gets 90 seconds and the download 120, and when a limit runs out, apt leaves the mirror it tried first and fetches again, keeping the files already fetched ([actions/runner-images#14823](https://github.com/actions/runner-images/issues/14823))
- `debug-ssh` prints apt's output when it installs the SSH server

## 3.0.0

- **Breaking:** `actions/pick-mac` is replaced by `actions/resolve-runners`, and the organization variable `MAC_RUNNER_SEEN` by one `OWN_RUNNER_<NAME>` per machine → pass `variables: ${{ toJSON(vars) }}` to the new action and read a job's runner as `fromJSON(needs.<job>.outputs.runners)[<hosted label>]`; `mac-runner/README.md` has the lines
- `resolve-runners` answers for every hosted label of a workflow, and a machine stands in only for the labels it names exactly, so an arm64 Mac never takes a `macos-15-intel` row; only a pull request's run may use one, and a pull request labelled `hosted-runners` stays hosted
- `mac-runner`: `--runners-per-vm` lets several runners share one virtual machine, the heartbeat is written only while a runner is free, and `--stands-in-for` names the hosted labels the machine replaces
- `unattended-failures.yml`: a reusable workflow that keeps one issue labelled `ci-unattended-failure` open while the newest scheduled or pushed run of a workflow is red, lists each job with its failed step or that it never got a runner, and closes it when the run is green again
- `capabilities/chrome` on macOS: jobs that share a machine install one at a time, and an install that finds the pinned build in place leaves it alone

## 2.13.0

- `mac-runner/`: a controller that runs an organization's macOS jobs in throwaway Tart virtual machines on a Mac it owns, one just-in-time runner per job, with no shared folder and a network that reaches the internet only; its README has the setup, the commands and the removal
- `actions/pick-mac`: sends a run's macOS jobs to that Mac while its heartbeat is fresh and to a GitHub-hosted runner otherwise; a consumer that does not use it changes nothing
- `capabilities/chrome`: on macOS the pinned Chrome now answers at the path `dart test` looks at, through a launcher, as it already did on Linux and Windows; a hosted runner's web rows ran against the image's own Chrome before
- `mac-runner-selftest.yml`: proves the pick, a job in a virtual machine and its network limits, by hand

## 2.12.0

- `tool/lint_shell.sh` has a seventh check, run in every consumer: a pipe may not end in a reader that quits early (`head`, a quiet or max-count `grep`, a `sed` quit) in tracked `*.sh`, `*.yml`, `*.yaml`, `hooks/*` and `.githooks/*`; after this upgrade, re-stamp and change the named lines to `sed -n 1p`, a plain `grep` sent to `/dev/null`, or a here-string
- The check no longer lets through a quiet `grep` fed by `printf` or `echo` of a variable: a variable that held a 34 KB text failed 3 of 30 runs. The 19 such lines in the workflows, the `oci-cache` action, `hooks/commit-msg`, `check_changelog_shape.sh`, `fetch_verified.sh` and the `tool/ci` scripts now read to the end
- `tool/lint_pipes.sh` is removed; its check is the one above

## 2.11.0

- `release.sh --gate`: a changelog heading whose entry carries the HTML-comment directive `release: hold` on a line of its own starts no release, on a push or on a run by hand, until a push removes the line, so a version can collect bullets over many pull requests; a heading without the line releases as before

## 2.10.0

- `check_changelog_shape.sh`: a bullet names an issue only as its link, `([#N](issue url))`, another repository's issue as `[owner/repo#N](url)`, and a reporter only as `reported by [@user](profile url)`; a bare number fails. Restamp a consumer in the PR that takes this version
- Chrome for Testing 158.0.8127.107, with chromedriver; the sha256s were re-verified against the downloads

## 2.9.1

- `gradle-cache`: the stop step waits up to 60 s until no Gradle daemon and no Kotlin compile daemon is left, then kills the PIDs it found, so the save no longer fails with `file changed as we read it`
- `gradle-cache`: a failed ghcr save no longer fails the job and ends in a `::warning::` that names the failure, as the gha save already did without one

## 2.9.0

- `absorbed-failures.yml`: a reusable workflow that keeps one `ci-absorbed-failure` issue with every failure the auto-retry absorbed; a weekly run lists each failed first attempt, read from the Actions API, with its failed step, a link and a 30-day count per job; a caller adds a stub on `schedule` and `workflow_dispatch`, and `retry.yml` is unchanged

## 2.8.0

- Stamped gates: `check_changelog_shape.sh`, `upgrade_pana.sh` and `verify_web_gate_dart.sh` join `stamped-files.txt`, so the drift check holds each consumer's copy to this release's
- The changelog shape check carries every rule both earlier copies had: no trailing period, no `###` or alert block, no link to a PR of this repository (one in another repository may be credited), Action then Breaking order, and a lead of at most 80 words → restamp a consumer in the PR that takes this release
- `deploy/.deploy/secrets.sh`: `upload org` sets org secrets instead of
  creating a repository environment named `org`, and `upload all` pushes
  both scopes

## 2.7.20

- `upgrade-check`: the Flutter SDK PR's description says the project may
  need migrating (Android build files, iOS and macOS setup, changed APIs),
  links the release notes and migration guides, and asks for a full test
  after the migration; the PR itself still changes only the `.fvmrc` pins

## 2.7.19

- `ios-simulator`: futureware-tech/simulator-action v6 (Node 24); `java`:
  actions/setup-java 6.2.0; `debug-ssh`: actions/upload-artifact 7.0.2
- `chrome`: Chrome 158.0.8127.88; `oci-cache`: oras 1.4.0, whose behavior
  changes (`blob fetch`/`blob delete` by digest, untagged `push --format
  json`) touch nothing the cache runs

## 2.7.18

- `android-emulator`: on Linux and macOS the emulator boots through the
  action's own script instead of reactivecircus/android-emulator-runner; it
  sends input and saves a snapshot only after the framework's services are
  published and the package manager answers, where it acted at
  `sys.boot_completed` and failed with "No service published for: input"
- `android-emulator`: the emulator renders with `-gpu swiftshader_indirect`;
  on the Ubuntu runner it rendered through lavapipe and died with an illegal
  instruction after the tests, which showed as "adb: device offline"
- `android-emulator`: Linux boots cold every run (about 22 s) and caches no
  snapshot; a boot that does not settle is retried once, cold; a snapshot is
  saved only when the step that made it succeeded, under a key that names
  the renderer, so no earlier snapshot is resumed

## 2.7.17

- `debug-ssh`: `tool/debug-ssh/connect.sh <owner/repo> <run-id>` waits for
  the tunnel's artifact and logs in; the address no longer has to be found
  in annotations, which appear only when the job ends
- `debug-ssh`: an SSH session gets the job's PATH and toolchain variables
  and starts in the workspace, so `fvm`, `cargo` and the rest are found
- `debug-ssh`: a tunnel that fails to open fails the step unless
  `optional: true`; `hold-minutes` keeps the runner after the tunnel opens,
  so a job can set up, open SSH and wait for `/tmp/stop`

## 2.7.16

- `tool/fetch_verified.sh`: the API fallback follows a redirect, so a release
  of a repository that moved (leoafarias/fvm is now btwld/fvm) resolves
  instead of failing on the 301 answer

## 2.7.15

- `fvm` and `debug-ssh` pass the job's token to `tool/fetch_verified.sh`, so
  its GitHub API fallback (2.7.14) is not refused at the anonymous rate limit,
  which shared runner addresses spend: the fvm download failed with 403

## 2.7.14

- `tool/fetch_verified.sh`: a GitHub release asset whose download URL fails is fetched through the GitHub REST API before the download gives up, with the pinned sha256 checked the same way; `oci-cache` passes its token so that call is not limited to the anonymous rate

## 2.7.13

- `android-emulator`: on Windows, a boot that does not complete in 600 s
  (seen on a resumed AVD snapshot, with no error) stops the emulator and
  boots it once more, cold, before the job fails; nothing has run on it yet

## 2.7.12

- `android-emulator`: on Linux and macOS, a boot that fails before the command starts boots once more, for the snapshot step and the run step; a command that ran and failed still fails the job

## 2.7.11

- `upgrade-check`: the flutter-sdk job bumps every `.fvmrc` in the repo and
  the lockfiles job refreshes every committed `pubspec.lock` outside
  `vendor/`, where both handled only the root and `example/`; a consumer's
  other app and package folders (a trimmed example shell, a benchmark package)
  no longer keep a stale SDK pin or lock

## 2.7.10

- Self-check's `oci-cache` round-trip runs on `macos-15`: GitHub retired the
  `macos-14` image on November 2, 2026, so a job on it fails before it starts
  with "The configuration 'macos-14-arm64-us-default' is not supported".
  Consumers that still ask for `macos-14` must move too
- `free-disk-space` uses jlumbroso/free-disk-space v2.0.0, whose
  `tool-cache` input is named `preinstalled-runtimes`; swap is still kept and
  the hosted tool cache is still left in place
- Pinned versions bumped (fvm 4.3.1 → 4.3.2, pinact 5.0.0 → 5.0.2, chrome
  154.0.8037.57 → 157.0.8103.38, oras 1.3.4 → 1.3.6); sha256s recomputed from
  the upstream release assets

## 2.7.9

- `oci-cache`: the oras install step no longer ends in a pipe that quits early, which died of SIGPIPE under `pipefail` (exit 141)
- Every pipe in this repository that fed an early-exit reader now feeds one that reads to the end: `sed -n 1p` for a first line, a plain grep sent to `/dev/null` for a match test (`android-emulator`, `fvm`, `oci-cache`, `debug-ssh`, `upgrade-check`, `release.sh`, `secrets.sh`)
- `tool/lint_pipes.sh`, run by `make check` and `self-check`, refuses a new
  early-exit reader after a pipe in this repo. It is not stamped into
  consumers

## 2.7.8

- `android-emulator`: the teardown watchdog also kills an orphaned Dart Development Service (from Dart 3.13.4 on macOS x64, where the `dart` launcher leaves DDS running as an orphan), but only when `flutter test` has no live child and the test log has been silent for two ticks in a row

## 2.7.7

- `android-emulator`: 2.7.5 matched the `sdkmanager` launcher by
  `bin/sdkmanager` in the emulator-version step, which the Windows runner
  ships as `bin/sdkmanager.bat`, so a Windows Android row that had to
  install the emulator or its system image died with "sdkmanager launcher
  not found". The step now matches both names
- Pinned versions bumped (chrome 153.0.8010.36 → 154.0.8037.57);
  sha256s recomputed from the upstream release assets
- `actions/setup-java` bumped from 6.0.0 to 6.0.1 in the `java` capability

## 2.7.6

- `oci-cache`: a restore into a tree the runner can write but does not own (the Linux image's root-owned Android SDK root) no longer fails on GNU tar's last step, which made every run a miss; GNU tar now keeps existing directories' metadata (`--no-overwrite-dir`), as bsdtar on macOS already did

## 2.7.5

- `android-emulator` finds `sdkmanager` (and, on Windows, `avdmanager`) by its `bin/` path under `cmdline-tools/`, not by a name glob that matched `lib/sdkmanager-classpath.jar`, and a missing launcher is a clear error

## 2.7.4

- Pinned versions bumped (fvm 4.3.0 → 4.3.1, chrome 152.0.7977.64 →
  153.0.8010.36, pinact 4.1.1 → 5.0.0); sha256s recomputed from the
  upstream release assets. `upgrade-check.yml` derives pinact's Go module
  major from the pin instead of hardcoding `v4`, which the 5.0.0 bump would
  have broken
- zizmor is held at 1.29.0 (`ZIZMOR_HOLD_BELOW` in `tool/versions.env`, honored by `upgrade.sh`): zizmor 1.30's `self-repository` audit wants `uses: $/…`, which [actionlint 1.7.12 rejects](https://github.com/rhysd/actionlint/issues/711), so no spelling passes both gates; the hold lifts when actionlint accepts `$/`
- `lint_shell.sh` gains a sixth check: no inline lint suppression in any tracked file (shellcheck, zizmor, actionlint, Dart analyzer, Python markers; Markdown excepted), and the six the fleet carried are fixed at their cause (explicit word-splitting via arrays; one value read from `versions.env`)

## 2.7.3

- `android-emulator`: Windows resumes its AVD snapshot from the ghcr
  backend like Linux and macOS. The earlier Windows resume failure was a
  snapshot taken on a system image the SDK archive never pinned (2.7.2
  fixed both); a miss now cold-boots with snapshots on so the quick-boot
  snapshot is written on kill and archived

## 2.7.2

- `android-emulator`'s ghcr SDK archive was never saved: its paths were
  built from `${{ env.ANDROID_HOME }}`, which is empty inside a composite
  action (a runner process variable, like `ImageVersion`), so every run
  logged "nothing to save" and re-installed the SDK. The root is now read
  in a step as a POSIX path
- The AVD snapshot key carries the system-image revision, read from the image's `Pkg.Revision` by the emulator-version step, so a snapshot is resumed only onto the build it was taken on; with the SDK archive hitting, the pair stays matched run to run

## 2.7.1

- `android-emulator`'s SDK cache key read `ImageVersion` from the `env`
  context, where it does not exist (it is a runner process variable), so
  the key ended in `-img` and would never roll with a runner-image update.
  Read in a step; fail loudly if empty

## 2.7.0

- `android-emulator` gains `sdk-cache-backend: ghcr`: the emulator, platform-tools and the API level's system image (~1 GB) are restored from the GitHub Container Registry before anything touches the SDK, keyed on the runner image version, and saved after the emulator is down; `make-target` forwards it from `cache-backend: ghcr`

## 2.6.3

- `oci-cache`: an archive that cannot be extracted is a miss with a warning, never a red job; Windows archives store symlink targets; a format version now sits in every tag, so existing archives re-save under the new rules
- `android-emulator` reads the emulator version from the SDK's
  `source.properties` (no execution needed); `emulator -version` on a fresh
  Linux runner printed nothing parseable and failed the row twice

## 2.6.2

- `oci-cache` refuses to run in a private repository (a package first pushed
  from one is private and counts against the plan's package storage — the
  opposite of what the capability is for). README documents the one-time
  visibility flip a public repo's owner makes after the first push

## 2.6.1

- `android-emulator` reads the emulator version from the whole
  `emulator -version` output (stderr included) instead of its first line:
  a fresh install prints an `.ini` warning first, which left the version
  empty and failed the row before any AVD work started

- `fvm` keys the SDK cache on the version named in `.fvmrc`, not on
  `hashFiles('.fvmrc')`: `fvm install` rewrites the file, so the save
  landed under a key no restore ever asked for and every run pushed a
  fresh ~780 MB copy (the duplicate SDK entries on the Actions cache)

## 2.6.0

- Added the `oci-cache` capability: `actions/cache` semantics (restore and save phases, an exact key, a floating fallback tag in place of restore-keys) with the GitHub Container Registry as the store, through a pinned, sha256-verified `oras` on every OS; credential-bearing paths are refused by name, and the saving job needs `packages: write`
- `gradle-cache` (`backend`), `fvm` (`sdk-cache-backend` + `cache-save`) and
  `android-emulator` (`avd-cache-backend`) can store on ghcr; `make-target`
  forwards one `cache-backend`. Default stays `gha` — no consumer changes
  behaviour until it opts in
- Added the `oci-cache-prune.yml` reusable workflow: deletes cache-package
  versions older than `retention-days` (default 14) and untagged ones;
  fallback tags are never pruned
- Self Check gains an oci-cache round-trip job on all three OSes (save,
  wipe, exact restore, fallback restore) — the one capability lint cannot
  prove

## 2.5.1

- `gradle-cache` no longer runs its save phase after an exact-key restore
  hit. GitHub never overwrites an existing key, so the save tarred ~1 GB
  (two minutes on Windows) only to be refused with "Unable to reserve
  cache". A `restore-keys` prefix hit is not exact and still saves

## 2.5.0

- Added a `save` gate to every cache capability (`gradle-cache`, `pods-cache` (auto-saving vs restore-only) and `android-emulator` as `avd-cache-save`), and one `cache-save` input on the shared `make-target` that forwards to all four; restores are unchanged
- Callers pass `cache-save: ${{ github.event_name != 'pull_request' }}` so the default branch is the one warm source; the defaults keep the save-always behaviour for callers that pass nothing
- `android-emulator` no longer caches or restores an AVD snapshot on
  Windows: the first warm Windows row (emulator 37.1.11, WHPX) loaded the
  snapshot and then never answered adb for the whole 600 s boot wait, while
  the same row cold-boots fine. Windows cold-boots every run (~5 min, green)
  until the resume is root-caused; Linux/macOS warm boots are unchanged
- Added the `cache-cleanup.yml` reusable workflow: on `pull_request:
  closed` it deletes every cache entry on the PR's merge ref, so dead
  archives never push live default-branch caches out of the quota.
  Owner-guarded; skipped for fork PRs (read-only token)

## 2.4.2

- Fixed the `android-emulator` AVD snapshot cache key never carrying the emulator version on Linux and macOS: the version is now read after the step installs `emulator` and `platform-tools` (idempotent), and the step fails when no version can be read, instead of keying on a constant

## 2.4.1

- Fixed the `action-refs` job failing on every run with no `pinact` change to make: its staging loop ended on a false test, so under `pipefail` the step died before it could commit, push or update the pull request
- Bumped pinned tools: fvm 4.1.2 → 4.3.0, zizmor 1.28.0 → 1.29.0, pinact
  4.1.0 → 4.1.1, Chrome 151 → 152
- Bumped pinned actions: checkout v7.0.1, labeler v7.0.0, setup-java v5.7.0,
  stale v11.0.0

## 2.4.0

- The opt-in composite sweep now owns **every** action `uses:` ref, not just the
  composite blind spot — renamed `composite-refs` → `action-refs`. It sweeps
  every whuppi/ci ref (workflows + composites, uniform) to the latest release AND
  pins every third-party action (workflows AND composites) to the latest SHA via
  `pinact`. No more split between Dependabot and a sweep across workflow-vs-composite
- This leaves Dependabot owning **only pub deps**. Consumers drop the whole
  `github-actions` ecosystem from `dependabot.yml` (not just `whuppi/ci*`), keep
  `sweepActions: true` + `CI_ACTIONS_TOKEN`, and get one PR for all action bumps
- The label/branch changed with the rename (`upgrade-action-refs` /
  `chore/action-refs`); a consumer on 2.3.0's short-lived `composite-refs` shape
  just re-points its wrapper

## 2.3.0

- Reverted Renovate (added in 2.2.0). Deleted the reusable `renovate.yml`. The
  self-hosted Renovate machine — a dashboard issue, a per-consumer `renovate.json5`,
  a status-check/token-scope surface — was far more than the one gap that
  actually bit us: composite `action.yml` refs Dependabot can't see
  ([dependabot-core#6704](https://github.com/dependabot/dependabot-core/issues/6704))
- Closed the Dependabot gap for composite refs with an opt-in `composite-refs` job in the reusable `upgrade-check.yml`: it sweeps every whuppi/ci ref across `.github` (workflows and composites) to the latest release, and pins third-party actions inside composites to the latest SHA via `pinact`; a consumer opts in with `sweepActions: true` and `CI_ACTIONS_TOKEN`, and adds `whuppi/ci*` to its Dependabot `ignore`
- Added `pinact` to the pinned tool supply chain (`PINACT_VERSION`), owned by
  `self-upgrade.yml` like actionlint/zizmor
- Renamed the org secret `RENOVATE_TOKEN` → `CI_ACTIONS_TOKEN` (same
  Workflows-scope PAT; `GITHUB_TOKEN` still can't write `.github/workflows/`).
  `secrets.sh`'s `org` scope stays — it's generic

## 2.2.0

- Added a reusable `renovate.yml`: self-hosted Renovate that each consumer calls from a thin wrapper, running against the calling repo and reading composite `action.yml`s; it needs a `RENOVATE_TOKEN` org secret with Contents, Workflows, Pull-requests and Issues write
- `secrets.sh` gained an `org` scope for org-wide secrets (`set org/KEY`)
- Removed the `whuppi-ci-refs` job from `upgrade-check.yml`. Renovate replaces it:
  the sweep needed a Workflows-scope token `GITHUB_TOKEN` couldn't provide, and
  Renovate reads composites natively. Consumers migrate to the `renovate.yml`
  wrapper and drop their Dependabot `github-actions` + `pub` config

## 2.1.0

- Added a `whuppi-ci-refs` job to the reusable `upgrade-check.yml`, which sweeps every `whuppi/ci/…@vX.Y.Z` ref across a consumer's `.github`, workflow files and vendored composite `action.yml`s alike, to the latest release in one reviewed PR; consumers drop `whuppi/ci*` from their Dependabot `github-actions` group

## 2.0.5

- Bumped the Chrome-for-testing pin to 150.0.7871.115 (with chromedriver),
  sha256s recomputed from the upstream release assets and re-verified by
  `fetch_verified`. The CDN prunes old versions, so consumers on the stale
  pin would start 404ing on web-test downloads

## 2.0.4

- Fixed `--stamp-changelog` crashing on a package's first-ever release: a 404 from pub.dev now means zero published versions, while any other non-200 still fails loudly

## 2.0.3

- The 2.0.2 mention escape didn't actually work: GitHub decodes HTML
  entities before scanning release notes for mentions, so `&#64;immutable`
  still credited the `immutable` org as a release contributor. Commit-list
  `@word` tokens are now wrapped in code spans instead — GitHub never
  mention-parses code — which also reads better, since these tokens are
  code annotations in the first place

## 2.0.2

- Release notes no longer mention-bomb strangers. The auto-generated commits
  collapsible embedded commit subjects verbatim, so a subject containing a
  bare `@word` (`@immutable`, `@override`, ...) became a GitHub mention and
  credited that account as a release contributor — device_io's first release
  listed the `immutable` org. Commit-list `@`s are now escaped as `&#64;`,
  which renders the same and mentions nobody

## 2.0.1

- Fixed the `release-tool` action swallowing every output `release.sh` writes, so a release run went green while releasing nothing; the action now maps `should_run`, `version`, `tag` and `has_release` outward

## 2.0.0

Two gate changes. **MAJOR**: a consumer must update its Makefile to adopt.

- **Action:** re-stamp all gates, pass `EXPECTED_PLATFORMS` from `make platforms`, and wire `make verify-web` to the new gate
- Added `tool/verify_web_gate.sh`, the shared dual-compiler web gate: it compiles a consumer's example under both `flutter build web` (dart2js) and `--wasm` (dart2wasm), since js-interop code that dart2js accepts can fail dart2wasm; it is registered in `stamped-files.txt`
- The stamped gates no longer default their SDK/config env vars. A
  `${VAR:-fvm dart}` fallback silently diverges a laptop from CI, so
  `analyze_core`, `platforms_gate`, and `verify_web_gate` now require
  `DART` / `FLUTTER` / `EXPECTED_PLATFORMS` and fail loud if unset. The one
  default lives in the consumer's Makefile, which passes them explicitly


## 1.0.8

Hardens the stamp quadrant — the one place local-shared files can drift, and
where this cluster's mistakes came from:

- Added `tool/stamped-files.txt`, the manifest of tool/ gates stamped verbatim
  into consumers (analyze_core, lint_shell, platforms_gate) — the single source
  of truth for "what is stamped", read by the workspace stamper and the guard
  below
- pr-checks' workflow-lint now fails a consumer PR whose stamped gate drifted
  from the whuppi/ci version it pins. Content drift is caught in CI, not by
  hand. Skipped on whuppi/ci itself (the canonical can't drift from itself). On
  adopting this version a consumer must re-stamp its gates, or the check flags
  the mismatch
- The three stamped gates now carry one standardized `do not edit` header naming
  the canonical and the re-stamp rule

## 1.0.7

Additive + internal — a new shared script plus two internal cleanups, no change
to any existing action or workflow contract, so a consumer already pinned gets
a no-op Dependabot bump until it adopts the script:

- Added `tool/platforms_gate.sh`, the shared pub.dev platform-support gate:
  runs pana pinned to `PANA_VERSION` on a lean snapshot and fails if any
  expected platform drops. Packages stamp it into their own `tool/` and call it
  from `make platforms`, so the gate stops being reimplemented per repo
- `tool/lint_shell.sh` no longer sources `lib.sh` (it used none of its helpers)
  — self-contained now, so it stamps into a package cleanly without dragging
  `lib.sh` along
- `self-upgrade.yml`: the pin-bump PR body no longer names specific assets
  (which over-claimed when only one moved); it points at the diff instead

## 1.0.6

Additive — a new shared script, no change to any existing action or workflow
contract, so a consumer already pinned gets a no-op Dependabot bump until it
adopts the script:

- Added `tool/analyze_core.sh`, the shared Dart static-analysis gate: a
  suppression-comment ban plus `dart analyze --fatal-infos` over the package's
  source and its example. Packages stamp it verbatim into their own `tool/`
  and call it from `make analyze`, so analyzer strictness — an INFO like
  `deprecated_member_use` failing the build the same as an error — can never
  drift between consumers again

## 1.0.5

Internal fix — no change to the caller / Makefile contract, so consumers get a
no-op Dependabot bump. But Windows CI now builds Flutter plugins that ship
Kotlin sources (file_picker, etc.) correctly:

- The `fvm` capability pins `PUB_CACHE` to the workspace drive on Windows runners, so a plugin with Kotlin sources builds: Kotlin's incremental compiler failed across the checkout drive and pub's cache drive ([flutter/flutter#105395](https://github.com/flutter/flutter/issues/105395), [flutter/flutter#88234](https://github.com/flutter/flutter/issues/88234), [flutter/flutter#136160](https://github.com/flutter/flutter/issues/136160)); the cache-key path follows the same drive

## 1.0.4

Supply-chain pin bump — no change to the caller / Makefile contract, so
consumers get a no-op Dependabot bump:

- Chrome-for-Testing bumped `150.0.7871.24` → `150.0.7871.46` (Chrome's ~4-week
  Stable cadence); the Chrome + ChromeDriver sha256s across Linux/macOS/Windows
  were recomputed and re-verified. Chrome's CDN prunes old versions, so a stale
  pin eventually 404s the download — keeping it fresh keeps the `chrome`
  capability working for every consumer

## 1.0.3

Internal only — no change to the caller / Makefile contract, so consumers get
a no-op Dependabot bump:

- ci now releases itself through the shared `release.sh` (the same engine
  consumers run via the release-tool action); `self_release.sh` is deleted.
  The internal-ref freeze became the `release_stamp_tree` hook in
  `tool/ci/release_hooks.sh` — the same per-repo extension mechanism
  pdf_manipulator uses for asset hashing. ci release notes now carry the same
  commits-since-last-release collapsible as every consumer release
- `release.sh`: `release_stamp_tree` hook point in `--discover`; runs on
  repos without a `pubspec.yaml` (title falls back to the repo slug, version
  stamp skips, pub.dev-only modes refuse); the `main` branch maps to the
  stable changelog lane; release commits use a per-commit bot identity
  (`git -c`) instead of persisting it into the repo config

## 1.0.2

Internal only — no change to the caller / Makefile contract, so consumers get a
no-op Dependabot bump:

- Auto-release: `self-release.yml` cuts the tag on a changelog-PR merge, via a
  `RELEASE_TOKEN` fine-grained PAT (the stamp commit edits workflow files, which
  the default token can't push). `make release` stays as a manual fallback
- Deploy secrets tooling (`deploy/.deploy/secrets.sh`) for the `release`
  environment
- Canonical `.gitignore` stamped
- Release stamp is now block-aware: every `whuppi/ci` checkout `ref` is frozen
  to the tag (previously a checkout missing a marker comment could leak
  `ref: main` into the release — a consumer's pinned `pr-checks` then pulled
  `main`'s tool scripts). The stamp self-verifies no `@main` / `ref: main`
  survives
- Release stamp identity is applied per-commit (`git -c`), never persisted to
  the repo config — a local `make release` no longer re-authors the
  maintainer's later commits as the bot

## 1.0.1

- fvm capability now runs `flutter pub get` after installing the SDK, so
  every make target runs against a resolved package. Fixes a cold-cache flake
  where a bare `dart analyze` (no `.dart_tool`) couldn't resolve dependency
  types and `strict-inference` flooded with spurious "can't infer" failures

## 1.0.0

Initial release — shared CI for whuppi's Flutter/Dart package repos:

- Reusable workflows: pr-checks, triage, auto-close, labels, retry,
  upgrade-check, release
- Composite actions: make-target + its capabilities, release-tool,
  matrix-filter, debug-ssh
- Pinned, sha256-verified tool supply chain (`tool/versions.env`) with its own
  daily upgrade radar, and versioned releases via internal-ref stamping
