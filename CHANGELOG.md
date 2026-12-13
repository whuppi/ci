# Changelog

Releases are cut from the top heading here by `self-release.yml`; consumers pin
an exact version and upgrade through grouped Dependabot PRs. Versioning rules
live in the README. Newest first.

## 7.0.0
<!-- release: hold -->

Breaking: a browser range no longer takes its words from Flutter's card, and three model keys change; the Mac runner's names change and `--org` is required; two inputs that named a person default to empty; two names a make target reads change; a full test gates whole jobs on the run's classes, and one action, one matrix block per class, one more block per class for a scarce runner, and two dispatch inputs change with it. The steps are the first three lines and the lines with an arrow.

- A model marks a runner `scarce` with one line stating why and its source. A pile row is generated into a `matrix-<class>-one-at-a-time` block beside the class's own, whatever its runner, and the job that carries one holds `strategy.max-parallel: 1`: one machine works at a time through a pile, gated like the class's job. The other rows of a scarce runner stay in their class's own job. `bad-matrix-block` knows the new blocks, and `tool/lint_workflows.sh` keeps `max-parallel` to those jobs and to the value 1 → nothing for a package with no pile row; a package that copies this repository's self-check adds the jobs with their marker lines
- A `values_from` table piles: `piles: <column>` makes a `*` row on a scarce runner one row per value of that column — the row sits on every cell of its pile, hands the pile's values to the check through the factor's own `arg` comma-joined, and is titled by `pile_label`. `each: "<why>"` keeps the values one machine each, `piled_why: "<why>"` justifies a pile where no runner is marked scarce, and the rest is refused (`scarce-unpiled`, `piles-not-scarce`, `pile-gap`, `pile-mixed-class`, `bad-table` for the pile column)
- A check's `timeout` is optional: a row of a check that states none carries no `timeout:` key, and its job runs under the platform's own default
- Breaking: the walk of one machine's values is one script: `walk_values` and the one definition of `bounded` in `tool/ci/capability_lib.sh` — one log group per value, a time limit per value only when the caller sets `WALK_VALUE_LIMIT`, going on after a failure, one error line naming the value, the table of results with the free disk after each value as information, and exit 1 when any value failed. No capacity, cost or margin figure exists anywhere: GitHub already bounds the machines, and the model never restates it → nothing
- Breaking: self-check's iOS work piles instead of parts: `check-ios-parts`, `PART` and `list_parts.sh` are gone, and `check-ios-runtimes` walks one major of `runtimes.txt` per row, one machine at a time, with no typed timeout. The table's `part` column became `major` beside a `# columns:` line, and every line is pair-wise. A version's install and first boot leave an asset and a dyld cache folder on disk; the walk lists the folders of each root (`reclaim_roots.txt`) before each install and, after the delete, removes each new one as root and checks it is gone, keeping what was there before (the answer is not read). Only the asset root sits under /System, so only it needs System Integrity Protection off, which GitHub's hosted images are, so the disk comes back between the versions of a pile → a package with its own part rows copies the Makefile's `check-ios-runtimes`
- Breaking: the support tool's runner-label table moved from `lib/src/runner_labels.dart` to the data file `tool/support_matrix/data/runner_labels.txt`, which the tool and the action lint both read, and the generic-code rule of `tool/ci/lint_actions.sh` keeps capability and system names out of generic code (the support tool's `lib` and `bin`, `capability_lib.sh`, `lint_actions.sh` past its own list line, `retry_run.sh`, `lint_workflows.sh`) → run `bash tool/stamp.sh` to re-stamp the support tool with its data file
- Breaking: this repository's workflows and actions are linted by `pr-checks.yml` through `tool/lint_workflows.sh`, which refuses logic in a `run:` block, a job with steps whose name is not `<kind>: <what>`, a matrix row typed outside a generated block, and a job that gates on its own first steps; a gate job is `uses: whuppi/ci/actions/judge-needs` with `needs: ${{ toJSON(needs) }}`, and a required check named by a job changes with the job's name → move the logic into a script, rename hand-written jobs to `<kind>: <what>`, write hand-written rows into `tool/support.yaml` and run `make support-write`, replace a gate's `if` chain with `judge-needs`, and update branch protection to the new check names
- A range's floor is computed from the calls the package makes. A range may be given with `tracks` alone (and `arch`): its floor is the greatest first version among the unexcepted calls of the seam folders, and the README says `<floor> and newer`. A maker's phrase `Latest N` names no floor and is refused (`bad-phrase`) → a browser range that named a card (`{ flutter: Chrome, tracks: bcd/chrome }`) becomes `{ tracks: bcd/chrome, arch: JavaScript }`; run `lock`, then `write`
- `floor` on a range is only for a computed range, with a `why` beside it, and only raises: a floor the calls already need is `stale-floor`, and a computed range with no versioned call is `no-floor`. `floor-twice` and the words `, and never below N` are gone → delete `floor` from a `flutter` or `stated` range
- The README block has three columns, and the document's table of supported versions loses `May also run from`: the oldest version the calls allow is the floor itself now → run `write`
- `needs` in a model names a call the compiled program makes that no scan of the seam folders sees, by its path in the compat data and a reason. It counts toward a range's floor like a scanned call. Found by running: the JavaScript that Dart 3.11 to 3.14 compiles calls `Array.prototype.at` where an async function rethrows, and in a Chrome before 92 such a program never completes
- A value's `capabilities` may be chosen by another factor (`{ by: browser, of: { chrome: { chrome: "{floor}" }, ... } }`), and a specific text refines `true` for one row key, so a floor value can ask for `chrome: 92` where the browser's value asks for `chrome: true`
- A factor the row chooses may name several base choices (`bases: [chrome, firefox]`): a row on one of them is not off base in that factor, so the floor row of a second browser is a base row and runs on every pull request
- The chrome capability installs a floor older than Chrome for Testing (which starts at 115) from the Chromium snapshots: the package pins a position and hashes for Linux, macOS arm64 and Windows x64. A Chrome older than 112 has only the old headless mode, which exits when the page has loaded, so each system's launcher opens a debugging port. `shared_pins.sh floors` asks the snapshot address
- A row can ask for the package's floor SDK: `fvm-floor: true` makes the fvm capability also install the Flutter version the package pins as `FLUTTER_FLOOR_VERSION` in its own `tool/versions.env`. `FVM_FLOOR_DART` and `FVM_FLOOR_FLUTTER` in the make target's environment name its programs, and the SDK cache key gains the floor version. Inside `linux-vm`, the guest installs and runs the floor SDK
- A Rust row inside `linux-vm` installs the caller's pinned `RUST_VERSION` with a hash-verified rustup-init. Cargo cache keys are ignored and the row builds from nothing, so its artifact links against the machine's glibc
- An exFAT row inside the Ubuntu 20.04 machine uses `exfat-fuse` and `exfat-utils` when its 5.4 kernel has neither the exFAT module nor a filesystem entry
- fvm installs on a Linux arm64 runner: `FVM_SHA256_LINUX_ARM64` is pinned and the daily upgrade moves it; `resolve-runners` takes `ubuntu-24.04-arm` by default
- `tool/sdk_floor.sh` (stamped) finds a package's real SDK floor: it steps down through Dart's stable releases, runs the command it is given with each in a copy of the package whose lower bound is moved, and names the oldest that passes and the first that fails with its output
- `tool/phone_browser.sh` (stamped) runs a suite of `dart test` in the browser of a phone: a package names it as the program of a platform in `dart_test.yaml`, and it opens the test program's page in Safari of the booted iOS simulator
- This repository's own rows gain the two browser floors (Chrome 92, Firefox 126) in place of the hand-written Firefox job, the floor SDK on three systems, a row on Linux arm64, and the phone browser on the newest iOS runtime and on 15.4
- The two macOS CocoaPods jobs of this repository's self-check run their example app through `tool/ci/pods_example.sh`; when that build fails, the job prints `pod install --verbose`'s own error in a group, since Flutter's build hides it
- A suite runs in Chrome and in Firefox on an Android emulator: `tool/phone_browser.sh` has the phones `android-chrome` and `android-firefox` (the page is opened by an intent, the port forwarded with `adb reverse`, Chrome's first-run screen switched off by its flag file). The `android-emulator` capability takes an image tag (`android-emulator-image: google_apis`, the image that carries Chrome), installs a pinned Firefox for Android (`android-emulator-firefox: true`; `FIREFOX_ANDROID_VERSION` and its two hashes, which the daily upgrade moves), and a row that writes no test report says `android-emulator-reconcile: false`
- The Firefox a row installs never updates itself (`DisableAppUpdate` in its policy file). Found by running: a Firefox 126 left to itself became 162 in place, and a floor row would then have run another browser than it names
- A browser range may name the range whose engine it is (`engine_of: chrome`): its floor is computed from its own calls like any other, and `check` proves from the compat data in the lock that the release at that floor is that engine, at an engine version no older than the named range's floor, the oldest a row runs (`engine-unknown`, `engine-differs`, `engine-below-rows`). So Edge, Opera or Samsung Internet is stated with its own floor and needs no row of its own
- The Mac runner names no owner: the label is `mac-vm` (was `whuppi-vm`), the state folder `~/.mac-runner` (was `~/.whuppi-mac-runner`), the job machines `mac-job-*` (were `whuppi-job-*`), the images `mac-runner-base` and `mac-runner` (were `whuppi-base` and `whuppi-runner`), Softnet's folder `/usr/local/mac-runner/bin` (was `/usr/local/whuppi/bin`), and `--org` has no default → on the Mac: `off`, `clean`, rename the two images with `tart rename`, move the state folder, copy Softnet and its sudoers line, add `--org <org>` to the service, start it again
- `triage.yml`'s `assignee` and `auto-close.yml`'s `maintainers-mention` default to empty, and empty assigns and mentions no one → a caller that wants either passes it (this repository passes its `assignee` from the organization variable `DEFAULT_ASSIGNEE`)
- The privileged jobs of `labels.yml`, `triage.yml`, `retry.yml`, `cache-cleanup.yml` and `registry-cache-prune.yml` run in any repository that is not a fork (`github.event.repository.fork != true`), not only in whuppi's; `self-release.yml` and `self-upgrade.yml` name this repository itself
- `tool/stamp.sh` (stamped, and it stamps itself) copies the files of `tool/stamped-files.txt` from the release tag a package's workflows pin: two different refs stop it, `main` is refused unless `STAMP_REF` names it, the executable bit is kept, and `--check` prints what drifted and copies nothing. The first time: `STAMP_REF=<tag> bash <checkout>/tool/stamp.sh`
- No workflow holds logic: every `run:` block is a short call of a script in `tool/ci/` with its test, and `tool/lint_workflows.sh` reads every workflow. `upgrade-check.yml` makes each of its pull requests through `actions/upgrade-pr`. The title check of `pr-checks.yml` is `tool/ci/check_title.sh`, which takes a workspace's own `tool/commit-types.txt` first
- This repository's pull requests run `pr-checks.yml` (`self-pr-checks.yml`), with the pull request's own scripts; the two jobs of `self-check.yml` that repeated it are gone
- On Windows no launcher can add the debugging port that a Chrome before 112 needs, so a package whose suite runs such a floor there passes `--remote-debugging-port=0` in its `dart_test.yaml`
- Inside `linux-vm` a row may ask for the floor SDK and the floor Chrome
- A capability's results reach its make target: `write_result` appends one `export <FOLDER>_<KEY>` line per result to the run's env file (`IOS_SIMULATOR_UDID`, `RUST_CACHE_HIT`), which `actions/run` sources → nothing to do; a check may read a result by name instead of a step output
- `rust` answers `cache-hit` and names its settings file `env-file`; `prebuilt` answers through its build step; `android-emulator` names the level and image it chose, and the runner image's version became `runner-image` so the emulator's keeps `ANDROID_EMULATOR_VERSION`
- Breaking: the mounted folder of the `fat-volume` capability reaches the target as `FAT_VOLUME_PATH`, the name of its own result, and `actions/setup` writes no name that is not a result → a package that reads `FAT_VOLUME` reads `FAT_VOLUME_PATH`
- Breaking: `pods-cache` takes `target: ios` (the default) or `macos`, caches `example/<target>/Pods`, and keys on that folder's `Podfile.lock`, which `pods_cache.sh` refuses to miss → commit `example/ios/Podfile.lock` (Flutter ignores `Pods/`, never the lock)
- A row names the pods-cache target with `pods-cache-target: macos` (default `ios`)
- `android-emulator/boot_levels.sh` is gone: self-check boots each level in a row of its own
- A row of a model may state `class: pair-wise` or `class: portability` to place it in a rarer run than it computes to; a commoner one, or the one it has, is `bad-row-class` → nothing for a model that names no class
- Self-check's rows run on every pull request, in one job per class gated whole on the `run-classes` answer so a row outside the run is never given a machine, and the Android levels, the iOS newest runtime with the image's base runtime and one row per iOS runtime part replace three hand-written jobs and the job that read their tables → nothing for a package
- The emulator's AVD is made by the Command-line Tools `tool/versions.env` pins (`ANDROID_CMDLINE_TOOLS_VERSION`, moved by the daily upgrade), installed when the runner lacks them. Found by running: the runner's 12.0 writes `target=android-0` for API 37.0, and its phone on the google_apis image lost its display service in a loop. Such an AVD is now refused before it boots
- A phone on an image a row names gets 4 GB of user data, room for a browser's APK; a step on the phone that fails prints the phone's crash log
- `upgrade-pr` makes its branch anew from the base every day and pushes it with force, and closes its open pull request when the base already has everything it brought. Found by reading this repository's daily upgrade: a kept branch saw "nothing changed" and stayed on its old base while the base moved on
- Breaking: runner labels hold one vocabulary and a row's class mark is the class's own name: `ubuntu-x64`, `ubuntu-arm64`, `macos-arm64`, `windows-x64`, and ` [portability]`, ` [pair-wise]` where `[P]` and `[pairs]` stood → a package's model gives a known runner its standard label (`runner-label`, `duplicate-runner-label`), then `make support-write` rewrites the blocks
- A factor may read its values from a table: `values_from` names the file and maps its columns (a `# columns:` header line; value, label, class, capabilities; a `runner` column filters the lines), and a row's cell may end in `*` for one row per line (`bad-table`)
- `label_base: true` names a factor's base choice in row names, and a `values_from` factor always names its values: the iPhone row reads `Phone browser Safari on an iPhone (macos-arm64)`, the first Android level `Android emulator API 21`
- `check` keeps names readable: `bad-label`, `duplicate-value-label`, `bad-kind`, `long-name`
- `check-ios-simulator` boots the newest runtime alone; iOS 15.5 joined the pair-wise rows
- The ledger of absorbed failures reads every attempt but the last, and lists a job GitHub cancelled before it had a machine as "never got a machine"
- Self-check's quick checks are gone: every base row runs on every pull request, so a quick check only ran the same check a second time on the same image
- An install of Ubuntu packages goes on when the index of a source fails that the packages do not come from (a vendor's repository on the runner that answers 403); before, any failed index ended the attempt
- `retry.yml` decides by the Actions API, not the event alone: a run whose jobs GitHub cancelled before their first step ("not acquired by Runner of type hosted", the macOS arm64 shortage since 2 November 2026) has those jobs re-run up to four attempts of the run on any runner, the one re-run of a real failure stays as it was, and a run a person cancelled or a newer push superseded is never re-run. The reading is `tool/ci/retry_run.sh`, offline-tested with a stub gh
- A job name of this repository says its runner by its label (`ubuntu-x64`, `ubuntu-arm64`, `macos-arm64`, `windows-x64`), hand-written jobs included, and `tool/lint_workflows.sh` refuses a name that says a runner word that is not a label, a row typed outside the markers of a generated matrix, and a job name that is not `<kind>: <what>` → a status check or a person that read one of the old hand-written names reads the new one (`capability: Rust and prebuilt (ubuntu-x64)` and the rest by the same rule)
- Breaking: `actions/matrix-filter` is gone. `actions/run-classes` answers once, before any row asks for a machine, which row classes the run takes part in, and its `classes` output is a JSON array: a weekly schedule and a plain pull request take base and portability, a manual run, a monthly schedule and a pull request to the production branch take all four, and a pull request's `test-pair-wise`, `test-ahead` and `test-all` labels add theirs → a package's Full Test runs the action in one job of its own, gated on the event, the schedule and the labels, gives each rows job `if: contains(fromJSON(needs.classes.outputs.classes), '<class>')` with the classes job in its `needs`, and drops the per-row gate step and every `steps.<gate>.outputs` condition
- Breaking: the generated matrix is one block per row class: `matrix-base`, `matrix-portability`, `matrix-pair-wise` and `matrix-ahead`. A block for a class with no rows, or no block for a class that has rows, is a `bad-matrix-block` problem, since GitHub refuses a matrix with no values → a package runs `make support-write`, puts each block in a rows job of its own, and has the rarer-class jobs wait on the base job (`if: always() && …`, running whatever it concluded on a schedule and a manual run)
- Breaking: a manual Full Test run takes no `filter` and no `portability` dispatch input: the name filter and the portability toggle die with `matrix-filter`, and every base and portability row runs on every pull request → a package drops the two inputs from its Full Test's `workflow_dispatch` and the `with:` entries that fed them; to widen a pull request's rows it adds a `test-` label, as before
- Self-check now asks for a machine only for rows it runs: base and portability on every pull request and the weekly run, pair-wise with its label, the monthly run and a manual run, and the rarer-class jobs wait on `rows-base`, which a pull request's failed base stops. The `quick` job takes its matrix from the `changes` job (`tool/ci/quick_rows.sh`, offline-tested), so a check no push touched is never given a machine either. The job-gate check of `tool/lint_workflows.sh` refuses a workflow job that decides whether it runs after the first two steps: every step past those two gated on an output of one of them is a finding, the row resolver's switch keys aside
- A `judge-needs` action (`actions/judge-needs`) fails a gate job when a job it needs failed or was cancelled, naming each one, and passes when each succeeded or was skipped → nothing for a package with no gate job; a gate job takes `uses: whuppi/ci/actions/judge-needs` with `needs: ${{ toJSON(needs) }}`

## 6.1.0

- The table of system symbols has five more: `CreateFileW` and `ReadFile` on Windows, and the three names a C library gives the address of `errno` (`__error` on Apple's systems, `__errno` on Android, `__errno_location` in glibc). Each value has its page and the quoted words, like the others
- `lock` no longer stops on a member of a plain object the browser returns, such as `IDBDatabaseInfo.name` of `indexedDB.databases()`. The compat data describes interfaces and has no entry for such an object, so the member is written to the lock with a note and no version, like an options object; the call that returns it carries the version. Before, it was `no-data`, and a package that read such a member could write no lock
- A release moves the README's link to `docs/SUPPORT.md` to the tag it cuts. The support tool writes that link from the pubspec's version (`doc_link`), and a package whose pubspec holds a placeholder between releases got a released README whose link named the placeholder's tag, a page that does not exist. `tool/ci/stamp_doc_link.sh` changes the link where `release.sh` changes the version
- The table has a fifth system, `linux`. Its number is the version of glibc that exports the symbol, read in glibc's own lists of exported symbols; the seven POSIX calls of the table have it. A range checks its calls against it with `tracks: native/linux`, and that range states its floor as a glibc version → nothing to do for a package whose model tracks no `native/linux`

## 6.0.0

Breaking: the test labels have new names, the labels file moves, and the support tool has a new folder. The steps are the first three lines.

- One family of labels runs the rows of a pull request, and each works by itself: `test-full` (every row of the supported range), `test-pair-wise` (the full list and the pair-wise rows), `test-ahead` (the full list and the rows ahead of the range), `test-all` (every row of every class). `ready-to-test` is `test-full`; `rows-pair-wise`, `rows-ahead` and `rows-all` are the other three. Before, the `rows-` labels only changed a run that `ready-to-test` had to start, so one of them alone ran nothing → a package's Full Test starts on any of them: `if: github.event.action == 'labeled' && startsWith(github.event.label.name, 'test-')`. `triage.yml` takes all four off when new commits are pushed
- `tool/labels.json` is a stamped file: the labels every repository carries, the four test labels and the labels of the automations among them. `labels.yml` syncs a repository to it → a package deletes its `.github/labels.json`; a label of its own domain goes into `.github/labels.extra.json`, in the same form, and a name in both is the package's
- The support tool is a Dart package under `tool/support_matrix/`: `bin/support_matrix.dart` (was `tool/support/support_gate.dart`), `bin/scan.dart`, `lib/src/`, `data/`, `test/` → a Makefile runs `dart run tool/support_matrix/bin/support_matrix.dart check`, after `dart pub get --directory=tool/support_matrix`. `tool/support.yaml`, `tool/support.lock.json` and `docs/SUPPORT.md` keep their names
- A package's format step must leave `tool/support_matrix/` alone: the files are stamped and keep the format of their source, so `dart format tool` makes every copy differ from its release
- This repository syncs its own labels (`self-labels.yml`) and labels its own pull requests and takes the test labels off on a push (`self-triage.yml`), through the workflows a package uses


Breaking: one capability has a new name. The steps are the first line.

- `capabilities/oci-cache` is `capabilities/registry-cache`, named for what it is: a cache kept in a container registry → a workflow changes `uses: whuppi/ci/actions/capabilities/oci-cache@…` to `…/registry-cache@…`, and a caller of the reusable workflow `oci-cache-prune.yml` calls `registry-cache-prune.yml`. What is stored, where, and every cache key are unchanged, so existing caches are still found. The override variables `OCI_CACHE_*` are `REGISTRY_CACHE_*`
- Every capability has its own check, a script beside it and a make target: `make check-firefox` asks a machine whether the pinned Firefox and geckodriver are the ones that run. A developer runs one on a machine that has the capability; a runner runs it after the capability set the machine up
- This repository has a support file of its own, `tool/support.yaml`: which check runs on which system. The rows of `self-check.yml`, its quick list and its path filters are generated from it, and `docs/SUPPORT.md` says what is proven where. A pull request runs each check it touched once on Linux; the label `ready-to-test` runs every row
- A row that asks for `headless-display` on a machine with no `xvfb-run` (macOS, Windows) fails with what to change. Before, it died with `xvfb-run: command not found`
- `tool/lint_shell.sh` (stamped) reads the files git lists, tracked or new. Before, a new script was linted only after it was added, so a local run passed where CI failed
- `capabilities/chrome` has a check that asks for Chrome for Testing by name, so the runner image's own Chrome does not pass for the pinned one
- `actions/upgrade-pr`: one pull request per kind of automatic upgrade, in two phases around the job's own change. `phase: prepare` finds the open pull request of the kind by its label and checks its branch out, or a new one; `phase: open` commits what changed and opens a draft, or updates the one that is open, and does nothing when nothing changed. This repository's daily upgrade uses it
- The rule against logic in YAML (`tool/ci/lint_actions.sh`, rule 1) also reads this repository's own workflows, `self-*.yml`; a rule holds every job name of `self-check.yml` to one form, `<kind>: <what>`, the form the support tool gives a generated row
- A Self Check run that fails on its first attempt is run again once, by the `retry.yml` a package uses, so a job that GitHub drops because no hosted Mac was free does not need a person


Breaking: a consumer changes its workflows when it upgrades. The steps are the first four lines.

- `make-target`, `setup` and `run` take `row` and `row-extra-keys` and no other input → a workflow that passed `make-target:`, `make-args:`, `java:` or any other input moves it into the row: `make-target:` is the key `make`, `make-args:` is `args`, every other input keeps its name as a key. `tool/row_keys.txt` is the one list of keys and holds each key's default in a second, tab-separated column
- Three row keys are renamed, so a key that switches a capability on equals that capability's folder name: `free-disk` is `free-disk-space`, `emulator` is `android-emulator`, `simulator` is `ios-simulator`. A row with an old key fails the step, as every key outside `tool/row_keys.txt` does
- `capabilities/rust`: the input `save-if` is `save`
- `matrix-filter` takes `row` and, when `classes` is empty, decides the run's classes itself: base and portability on every run; pair-wise and ahead on a scheduled run, on a pull request to the `prod-branch` (default `prod`), and on a pull request that carries the label `rows-pair-wise`, `rows-ahead` or `rows-all` → a package adds the three labels to its `.github/labels.json` and passes `row: ${{ toJSON(matrix) }}`. It outputs `classes`, the classes the run includes
- Every action's logic is a script beside its `action.yml`, with a test that runs offline; the YAML passes inputs and calls the script. `tool/ci/capability_lib.sh` holds what the scripts share (the repository root, the root prefix, the result file). Nothing changes for a consumer
- `tool/ci/lint_actions.sh` holds this repository's rules for an action and is the third part of `make lint-actions`: no logic in YAML, a test for every script, one form for results, overrides and error lines, a row key equal to its capability's folder name, and every capability proven by a self-check job or excused with a reason
- `make lint-actions` fails on a finding of actionlint on a developer's machine. Before, a finding was printed and the target still passed there; only CI failed
- `make test-tools` finds every `*_test.sh` itself, so a new test needs no line in the Makefile
- `capabilities/chrome` and `capabilities/firefox` take `floor`, and a row's `chrome` or `firefox` may be a major version: the capability installs that floor build from the pins in the package's own `tool/versions.env` (`CHROME_FLOOR_VERSION`, `FIREFOX_FLOOR_VERSION` and their sha256 lines), each download verified. The shared pins job checks every day that each floor build can still be downloaded
- `capabilities/android-emulator` boots every API level from 21 to 37.0. `levels.txt` is the list, with each level's image kind (`default` below 30, `aosp_atd` from 30). The phone has 2048 MB. The wait for a ready device asks only for what every level has, and no `adb` call can wait without end, so the boot limit is a limit. An emulator that does not settle prints what the device reports
- `capabilities/android-emulator` takes `reconcile` (default `true`); `false` runs a command that is not a Flutter test run
- `capabilities/ios-simulator` takes `runtime`, and a row takes `ios-simulator-runtime`: empty for the selected Xcode's own, `newest`, or a version of `runtimes.txt` (15.2 to 26.5; macOS 15 refuses the 15.0 runtime). A version the machine lacks is installed: iOS 15 from Apple's public package, pinned by sha256 in `tool/versions.env`; 16.0 and later by `xcodebuild -downloadPlatform`. The action outputs `udid` and `version`. The daily upgrade job reports a released iOS that `runtimes.txt` lacks. `xcrun simctl runtime delete` does not give back the disk of an iOS 18 or later runtime, so a job that installs several of them on one machine runs out of disk after about three
- A row inside `linux-vm` may ask for `chrome`, `firefox`, `headless-display` and `fat-volume: fat`; they are installed in the guest. A key that cannot work there (`java`, `rust`, `prebuilt`, `fat-volume: exfat`, the emulator and every macOS key) fails the step with its reason
- The README's support block links to the support page at the tag of the package's own version, so the page a reader opens matches the release they installed
- `tool/words_guard.sh` also reads `description:` and `name:` lines of YAML and `::error::` strings
- Self-check proves the two phone capabilities from their tables: one Linux runner goes through `levels.txt` in turn, and one Mac through each part of `runtimes.txt`, with a time limit per version and one table of results at the end. Base versions on every pull request and every week; every version on the first of each month and on a pull request labelled `rows-pair-wise` or `rows-all`
- The floor of Safari in Flutter's table is 15.6 and Apple published no 15.6 simulator; 15.5 is the nearest runtime, and `docs/CAPABILITY_ROADMAP.md` says so

## 3.7.0

- `tool/support/` is a stamped tool. A package writes one model, `tool/support.yaml`: the systems, versions and browsers it supports, the checks it has, and the rows that run them. `dart tool/support/support_gate.dart check` computes every cell of that model, gives each one a verdict, and fails on a cell with no verdict, on a rule that matches no cell, and on a generated block that differs from the model. The same tool writes `docs/SUPPORT.md`, the support block of the README and the matrix blocks of the workflows. `tool/support/README.md` describes every key and command
- The support tool reads the folders a model names as seams, finds every call the package makes outside Dart (a browser API, a system symbol), and computes the lowest version that has all of them: browsers from MDN's compatibility data, systems from `tool/support/data/native_symbols.yaml`, a table in which every value carries the vendor's page and the words that prove it
- `make-target`, `setup` and `run` take `row`, a matrix row as JSON: `row: ${{ toJSON(matrix) }}`. A key of the row wins over the input of the same name. A key that `tool/row_keys.txt` does not list fails the step, so a mistyped capability stops the row; before, the row ran without the capability. Keys a workflow keeps for its own use go in `row-extra-keys`. The single inputs work as before → a consumer may replace its `chrome: ${{ matrix.chrome || 'false' }}` lines with the one `row` line
- `make-target` is two actions, `setup` (every capability) then `run` (the make target and the cache saves). A package that needs steps of its own between them calls the two itself. When `setup` fails, `run` does not start
- `make-target` takes `make-args` (`NAME=value` words passed to make, checked before they reach a shell) and `api-level` (the Android emulator's API level), so a row is a make target plus variables, the command a developer types
- `matrix-filter` takes the row's `class` (base, portability, pair-wise or ahead) and the run's `classes`, and skips a row whose class the run does not include. A row without a class behaves as before
- `capabilities/firefox` installs a pinned Firefox (162.0) and a pinned geckodriver (0.37.1) on Linux, macOS and Windows, each download checked against its sha256 in `tool/versions.env`. Before, it used the runner image's Firefox, whose version moved with the image. The daily pin radar bumps both. The install is `install.sh` beside the action, with a test that runs offline
- `capabilities/rust`, behind `rust: true`: the Rust toolchain of the caller's `RUST_VERSION`, one cargo target directory, and its caches, for a package that builds a native engine from vendored crates (`rust-vendor-paths` names them). Off by default
- `capabilities/prebuilt`, behind `prebuilt: true`: an artifact built from vendored source is restored from a cache keyed by that source's revisions, and built by the make targets of `prebuilt-make` when the cache did not bring it
- `capabilities/fat-volume`, behind `fat-volume: fat` or `fat-volume: exfat`: a FAT32 or exFAT volume on Linux, macOS or Windows, writable by the job's user. The make target finds its folder in `FAT_VOLUME`
- `capabilities/linux-vm`, behind `linux-vm: ubuntu-20.04` in a row: the make target runs inside a pinned Ubuntu 20.04 cloud image booted under KVM on a Linux runner, so a test meets that release's own kernel (5.4) and C library (glibc 2.31), which no hosted runner has and no container can give. The Flutter SDK the runner installed is copied into the machine, `linux-packages` are installed there, and `test-results/` comes back. A row that also asks for Java, a browser, a virtual display, an emulator, a FAT volume, Rust, a prebuilt artifact or the Gradle cache is refused with the keys named, before anything starts
- `tool/pins.sh` is a stamped file: `load_pins tool/versions.env` reads a pin as a default, and a variable that is already set wins. `platforms_gate.sh` reads its pins through it → `make platforms PANA_VERSION=<x>` now runs that version for one run
- `upgrade-check.yml` takes `pins: true`: one job raises the pins every package shares (`PANA_VERSION`; `MDN_BCD_VERSION` with its sha256; `FLUTTER_PLATFORMS_REF` with its sha256; each only when the package's `tool/versions.env` has the key), then runs the package's own `tool/ci/upgrade.sh apply` when the package has one, makes the support lock and the generated files again when a shared pin moved, and opens or updates one draft pull request under `upgrade-pins` → a consumer whose `tool/ci/upgrade.sh` only raises pana deletes that file and its own `pins` job, and grants the calling job `contents: write`, `issues: write` and `pull-requests: write`
- `tool/support/lock.sh` is a stamped file: it fetches Flutter's platforms file and MDN's compat data by the pins in `tool/versions.env`, each checked against its sha256, and writes the support lock. `tool/fetch_verified.sh` is stamped with it
- The daily radar checks that the Ubuntu image of `capabilities/linux-vm` can still be downloaded
- `resolve-runners` gives a pull request from another repository GitHub's runners only; an organization's own machine never runs it
- `tool/words_guard.sh` and `tool/words.tsv` are stamped files: the guard fails a doc or a comment that uses a word the table retired, and prints the word to write

## 3.6.1

- Windows steps no longer need `unzip`. GitHub's Windows image of 2026-12-07 no longer carries it in Git bash, so `capabilities/fvm` died at `unzip: command not found` on a machine of that image
- Archives are unpacked by `tool/ci/unpack_zip.sh <zip> <dest-dir> [member]`: `unzip` where the machine has one, Windows' own `tar.exe` when it has none. `capabilities/fvm`, `capabilities/chrome`, `capabilities/oci-cache` and `debug-ssh` call it → no change for a consumer

## 3.6.0

- `tool/web_report_check.dart` is a stamped tool: `dart tool/web_report_check.dart <report.json> <browser>` reads the JSON report of `dart test --file-reporter json:` and fails unless every suite ran in that browser and at least one test passed; it prints what was skipped and why. `dart test` exits 0 when every test was skipped, so a browser row could end green having run nothing → a consumer's Makefile target runs it after the tests
- `tool/web_driver.sh` is a stamped tool: `web_driver.sh <chrome|firefox|safari> <port> -- <command> [args...]` starts chromedriver, geckodriver or safaridriver, waits until the port accepts a connection, runs the command, ends the driver and exits with the command's exit code. It replaces a fixed `sleep` after the driver start; `firefox` also finds geckodriver in `$GECKOWEBDRIVER` when it is not on PATH
- `capabilities/firefox` prints the geckodriver it finds, or a warning when the runner has none; a `dart test -p firefox` row needs no driver, a `flutter drive` row does

## 3.5.0

- `make-target` takes `safari: true`, and `capabilities/safari` is the action behind it: on a macOS runner it switches Safari's remote automation on, which a test runner that drives Safari through `safaridriver` needs (Dart's `test` does from 1.33.0), and prints the driver's and Safari's versions; on another system it fails the job → a consumer adds a macOS row that runs its web tests with `-p safari` and sets `safari: true`; with `test` below 1.33.0 the row ends in "Timed out waiting for Safari to connect"

## 3.4.0

- `make-target` takes `firefox: true`, and `capabilities/firefox` is the action behind it: the runner image's own Firefox on Linux, macOS and Windows, with the prompt of `navigator.storage.persist()` answered "allow" through a policy file. Firefox asks the user there and waits, so a browser test of persistence never ended → a consumer adds a row that runs its web tests with `-p firefox` and sets `firefox: true`
- The Firefox is the image's, so its version moves with the image; the action prints it

## 3.3.1

- The iOS launch watchdog's header and the architecture doc name the Flutter issue it works around ([flutter/flutter#181771](https://github.com/flutter/flutter/issues/181771)) and when it may go: the tool is fixed from Flutter 3.51 on

## 3.3.0

- An iOS simulator row ends a launch that lost Flutter's VM-service line and starts it again: when "Waiting for VM Service port to be available" stays the last output for 120 seconds (`IOS_LAUNCH_BOUND`), the target and the app in the simulator are ended and the target starts again, up to 2 more times (`IOS_LAUNCH_RESTARTS`), and the log says so. Flutter's tool waits for that line with no limit and the app can print it before the log stream has attached, so a row sat until the job's limit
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
- Every apt install of the shared actions (`linux-packages`, `headless-display`, `debug-ssh`) goes through `tool/ci/apt_install.sh`: the index gets 90 seconds and the download 120, and when a limit runs out the mirror apt tries first leaves the runner's list and the fetch is tried again, with the files already fetched kept. A hosted runner's regional mirror sometimes serves packages at a crawl, and apt, which has no minimum speed, stayed on it until the job's limit ([actions/runner-images#14823](https://github.com/actions/runner-images/issues/14823))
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

- `tool/lint_shell.sh` has a seventh check, which runs in every consumer: a pipe may not end in a reader that quits early (`head`, a quiet or max-count `grep`, a `sed` quit) in tracked `*.sh`, `*.yml`, `*.yaml`, `hooks/*` and `.githooks/*`. Under `pipefail` the writer of such a pipe can die of SIGPIPE, so the step fails at random. After this upgrade, re-stamp, then change your own lines the check names: `sed -n 1p` for a first line, a plain `grep` sent to `/dev/null` for a match test, or a here-string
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

- `absorbed-failures.yml`: a reusable workflow that keeps one
  `ci-absorbed-failure` issue per repository with every failure the
  auto-retry absorbed. Run weekly from a schedule, it reads the Actions API
  for runs that took a second attempt and lists each failed first-attempt
  job, its failed step and a link, with a 30-day count per job. Add a
  caller stub on `schedule` and `workflow_dispatch` to use it; `retry.yml`
  is unchanged.

## 2.8.0

- Stamped gates: `check_changelog_shape.sh`, `upgrade_pana.sh` and
  `verify_web_gate_dart.sh` join `stamped-files.txt`, so the drift check
  now holds each consumer's copy to this release's. The changelog shape
  check carries every rule both earlier copies had: no trailing period, no
  `###` or alert block, no link to a PR of the same repository (one in
  another repository may be credited), Action then Breaking order, and a
  lead of at most 80 words. Restamp a consumer in the PR that takes this
  release.
- `deploy/.deploy/secrets.sh`: `upload org` sets org secrets instead of
  creating a repository environment named `org`, and `upload all` pushes
  both scopes.

## 2.7.20

- `upgrade-check`: the Flutter SDK PR's description says the project may
  need migrating (Android build files, iOS and macOS setup, changed APIs),
  links the release notes and migration guides, and asks for a full test
  after the migration; the PR itself still changes only the `.fvmrc` pins.

## 2.7.19

- `ios-simulator`: futureware-tech/simulator-action v6 (Node 24); `java`:
  actions/setup-java 6.2.0; `debug-ssh`: actions/upload-artifact 7.0.2.
- `chrome`: Chrome 158.0.8127.88; `oci-cache`: oras 1.4.0, whose behavior
  changes (`blob fetch`/`blob delete` by digest, untagged `push --format
  json`) touch nothing the cache runs.

## 2.7.18

- `android-emulator`: on Linux and macOS the emulator boots through the
  action's own script instead of reactivecircus/android-emulator-runner; it
  sends input and saves a snapshot only after the framework's services are
  published and the package manager answers, where it acted at
  `sys.boot_completed` and failed with "No service published for: input".
- `android-emulator`: the emulator renders with `-gpu swiftshader_indirect`;
  on the Ubuntu runner it rendered through lavapipe and died with an illegal
  instruction after the tests, which showed as "adb: device offline".
- `android-emulator`: Linux boots cold every run (about 22 s) and caches no
  snapshot; a boot that does not settle is retried once, cold; a snapshot is
  saved only when the step that made it succeeded, under a key that names
  the renderer, so no earlier snapshot is resumed.

## 2.7.17

- `debug-ssh`: `tool/debug-ssh/connect.sh <owner/repo> <run-id>` waits for
  the tunnel's artifact and logs in; the address no longer has to be found
  in annotations, which appear only when the job ends.
- `debug-ssh`: an SSH session gets the job's PATH and toolchain variables
  and starts in the workspace, so `fvm`, `cargo` and the rest are found.
- `debug-ssh`: a tunnel that fails to open fails the step unless
  `optional: true`; `hold-minutes` keeps the runner after the tunnel opens,
  so a job can set up, open SSH and wait for `/tmp/stop`.

## 2.7.16

- `tool/fetch_verified.sh`: the API fallback follows a redirect, so a release
  of a repository that moved (leoafarias/fvm is now btwld/fvm) resolves
  instead of failing on the 301 answer.

## 2.7.15

- `fvm` and `debug-ssh` pass the job's token to `tool/fetch_verified.sh`, so
  its GitHub API fallback (2.7.14) is not refused at the anonymous rate limit,
  which shared runner addresses spend: the fvm download failed with 403.

## 2.7.14

- `tool/fetch_verified.sh`: a GitHub release asset whose download URL fails
  is fetched through the GitHub REST API before the download gives up; the
  pinned sha256 is checked the same way. The release-download URL of oras
  1.3.6 answered 504 for hours while the API served the asset, which failed
  every `oci-cache` row on every consumer. `oci-cache` passes its token so
  the API call is not limited to the anonymous rate.

## 2.7.13

- `android-emulator`: on Windows, a boot that does not complete in 600 s
  (seen on a resumed AVD snapshot, with no error) stops the emulator and
  boots it once more, cold, before the job fails; nothing has run on it yet.

## 2.7.12

- `android-emulator`: on Linux and macOS, reactivecircus sends
  `input keyevent 82` as soon as `sys.boot_completed` reads 1, before the
  input service is published, and the step failed with "No service published
  for: input" (reactivecircus#432). A boot that fails before the command
  starts now boots once more, for the snapshot step and the run step; a
  command that ran and failed still fails the job.

## 2.7.11

- `upgrade-check`: the flutter-sdk job bumps every `.fvmrc` in the repo and
  the lockfiles job refreshes every committed `pubspec.lock` outside
  `vendor/`, where both handled only the root and `example/`; a consumer's
  other app and package folders (a trimmed example shell, a benchmark package)
  no longer keep a stale SDK pin or lock.

## 2.7.10

- Self-check's `oci-cache` round-trip runs on `macos-15`: GitHub retired the
  `macos-14` image on November 2, 2026, so a job on it fails before it starts
  with "The configuration 'macos-14-arm64-us-default' is not supported".
  Consumers that still ask for `macos-14` must move too.
- `free-disk-space` uses jlumbroso/free-disk-space v2.0.0, whose
  `tool-cache` input is named `preinstalled-runtimes`; swap is still kept and
  the hosted tool cache is still left in place.
- Pinned versions bumped (fvm 4.3.1 → 4.3.2, pinact 5.0.0 → 5.0.2, chrome
  154.0.8037.57 → 157.0.8103.38, oras 1.3.4 → 1.3.6); sha256s recomputed from
  the upstream release assets.

## 2.7.9

- `oci-cache`: the oras install step ended in `oras version` piped into a
  reader that quits after the first line. oras writes its version lines one
  by one, so when the reader quit first, oras died of SIGPIPE and the step
  failed with exit code 141 under `pipefail`. It hit the Android compile row
  of a consumer's weekly Full Test twice in a row. Every pipe in this repo
  that fed an early-exit reader now feeds one that reads to the end:
  `sed -n 1p` for the first line, a plain grep sent to `/dev/null` for a
  match test (`android-emulator`, `fvm`, `oci-cache`, `debug-ssh`,
  `upgrade-check`, `release.sh`, `secrets.sh`).
- `tool/lint_pipes.sh`, run by `make check` and `self-check`, refuses a new
  early-exit reader after a pipe in this repo. It is not stamped into
  consumers.

## 2.7.8

- `android-emulator`: from Dart 3.13.4 (Flutter 3.47.5) on macOS x64, the
  `dart` launcher starts the Dart Development Service in a second process
  and exits, so DDS runs as an orphan instead of a child of `flutter test`.
  The teardown watchdog only looked for DDS as the child, so the DDS
  teardown hang (flutter#187984) ran until the job timed out. It now also
  kills an orphaned DDS, but only when `flutter test` has no live child and
  the test log has been silent for two ticks in a row.

## 2.7.7

- `android-emulator`: 2.7.5 matched the `sdkmanager` launcher by
  `bin/sdkmanager` in the emulator-version step, which the Windows runner
  ships as `bin/sdkmanager.bat`, so a Windows Android row that had to
  install the emulator or its system image died with "sdkmanager launcher
  not found". The step now matches both names.
- Pinned versions bumped (chrome 153.0.8010.36 → 154.0.8037.57);
  sha256s recomputed from the upstream release assets.
- `actions/setup-java` bumped from 6.0.0 to 6.0.1 in the `java` capability.

## 2.7.6

- `oci-cache`: a restore into a tree the runner can write into but does
  not own (the hosted Linux image's Android SDK root is root-owned) failed
  on GNU tar's final step — restoring mode and mtime on the existing
  directories — and was treated as a miss on every run, so the Android
  SDK archive re-downloaded and re-pushed each time. GNU tar restores now
  keep existing directories' metadata (`--no-overwrite-dir`); bsdtar on
  macOS already did.

## 2.7.5

- `android-emulator` located `sdkmanager` (and, on Windows, `avdmanager`)
  by a name glob under `cmdline-tools/`, which also matches
  `lib/sdkmanager-classpath.jar`; on the current runner image `find`
  listed the jar first and bash executed a zip archive, so every cold
  Android row died in the emulator-version step and the SDK archive for
  the new image could never be saved. The launchers are now matched by
  their `bin/` path, and a missing launcher is a clear error.

## 2.7.4

- Pinned versions bumped (fvm 4.3.0 → 4.3.1, chrome 152.0.7977.64 →
  153.0.8010.36, pinact 4.1.1 → 5.0.0); sha256s recomputed from the
  upstream release assets. `upgrade-check.yml` derives pinact's Go module
  major from the pin instead of hardcoding `v4`, which the 5.0.0 bump would
  have broken.
- zizmor is held at 1.29.0 (`ZIZMOR_HOLD_BELOW` in `tool/versions.env`,
  honored by `upgrade.sh`): 1.30 adds a `self-repository` audit that wants
  in-repo actions referenced as `uses: $/…`, and actionlint 1.7.12 rejects
  that form (rhysd/actionlint#711) — no spelling passes both gates. The
  hold lifts when actionlint accepts `$/`.
- `lint_shell.sh` gains a sixth check: no inline lint suppression in any
  tracked file (shellcheck, zizmor, actionlint, Dart analyzer, Python
  markers; Markdown excepted, config-file policy out of scope). The rule
  "fix the cause, never silence the finding" had no wall; the six
  suppressions the fleet carried are fixed at their cause in this release
  (explicit word-splitting via arrays; one value read from `versions.env`
  instead of sourcing it).

## 2.7.3

- `android-emulator`: Windows resumes its AVD snapshot from the ghcr
  backend like Linux and macOS. The earlier Windows resume failure was a
  snapshot taken on a system image the SDK archive never pinned (2.7.2
  fixed both); a miss now cold-boots with snapshots on so the quick-boot
  snapshot is written on kill and archived.

## 2.7.2

- `android-emulator`'s ghcr SDK archive was never saved: its paths were
  built from `${{ env.ANDROID_HOME }}`, which is empty inside a composite
  action (a runner process variable, like `ImageVersion`), so every run
  logged "nothing to save" and re-installed the SDK. The root is now read
  in a step as a POSIX path.
- The AVD snapshot key carries the system-image revision. A snapshot is
  guest RAM taken on one build of `system-images;android-N;aosp_atd;x86_64`;
  resumed onto a re-published build it comes up with dead system services
  (the action's first `adb shell input keyevent 82` failed with "No service
  published for: input" on 3 of 4 Linux rows). The emulator-version step
  installs the image alongside the emulator and reads its `Pkg.Revision`;
  with the SDK archive hitting, the pair stays matched run to run.

## 2.7.1

- `android-emulator`'s SDK cache key read `ImageVersion` from the `env`
  context, where it does not exist (it is a runner process variable), so
  the key ended in `-img` and would never roll with a runner-image update.
  Read in a step; fail loudly if empty.

## 2.7.0

- `android-emulator` gains `sdk-cache-backend: ghcr`: the emulator,
  platform-tools and the API level's system image (~1 GB) are restored from
  the GitHub Container Registry before anything touches the SDK, keyed on
  the runner image version (a new image rolls the key), and saved after the
  emulator is down. Every Linux/macOS row otherwise re-downloaded them
  through sdkmanager (1–2 min). `make-target` forwards it from
  `cache-backend: ghcr`.

## 2.6.3

- `oci-cache`: an archive that cannot be extracted is a miss with a warning,
  never a red job; Windows archives store symlink targets (Git-bash tar
  cannot create symlinks — the Flutter SDK has a few, and every Windows row
  failed on restore); a format version now sits in every tag and is bumped
  with this change, so the existing archives re-save under the new rules.
- `android-emulator` reads the emulator version from the SDK's
  `source.properties` (no execution needed); `emulator -version` on a fresh
  Linux runner printed nothing parseable and failed the row twice.

## 2.6.2

- `oci-cache` refuses to run in a private repository (a package first pushed
  from one is private and counts against the plan's package storage — the
  opposite of what the capability is for). README documents the one-time
  visibility flip a public repo's owner makes after the first push.

## 2.6.1

- `android-emulator` reads the emulator version from the whole
  `emulator -version` output (stderr included) instead of its first line:
  a fresh install prints an `.ini` warning first, which left the version
  empty and failed the row before any AVD work started.

- `fvm` keys the SDK cache on the version named in `.fvmrc`, not on
  `hashFiles('.fvmrc')`: `fvm install` rewrites the file, so the save
  landed under a key no restore ever asked for and every run pushed a
  fresh ~780 MB copy (the duplicate SDK entries on the Actions cache).

## 2.6.0

- Added the `oci-cache` capability: actions/cache semantics (restore / save
  phases, exact key, a floating fallback tag in place of restore-keys) with
  the GitHub Container Registry as the store, via a pinned, sha256-verified
  `oras` on every OS. GitHub Packages is free and uncapped for public
  packages and Actions pulls with GITHUB_TOKEN are free, so the big, stable
  archives leave the 10 GB Actions-cache quota. Credential-bearing paths
  are refused by name. Needs `packages: write` on the job that saves.
- `gradle-cache` (`backend`), `fvm` (`sdk-cache-backend` + `cache-save`) and
  `android-emulator` (`avd-cache-backend`) can store on ghcr; `make-target`
  forwards one `cache-backend`. Default stays `gha` — no consumer changes
  behaviour until it opts in.
- Added the `oci-cache-prune.yml` reusable workflow: deletes cache-package
  versions older than `retention-days` (default 14) and untagged ones;
  fallback tags are never pruned.
- Self Check gains an oci-cache round-trip job on all three OSes (save,
  wipe, exact restore, fallback restore) — the one capability lint cannot
  prove.

## 2.5.1

- `gradle-cache` no longer runs its save phase after an exact-key restore
  hit. GitHub never overwrites an existing key, so the save tarred ~1 GB
  (two minutes on Windows) only to be refused with "Unable to reserve
  cache". A `restore-keys` prefix hit is not exact and still saves.

## 2.5.0

- Added a `save` gate to every cache capability — `gradle-cache`,
  `pods-cache` (auto-saving `actions/cache` vs restore-only) and `android-emulator`
  (`avd-cache-save`) — and one `cache-save` input on the shared
  `make-target` that forwards to all four. Restores are unchanged. GitHub
  scopes a cache to the ref that wrote it and lets a PR read only its base
  and the default branch, so an archive written from `refs/pull/N/merge`
  is invisible to every other PR and only spends quota (a Gradle home is
  ~1 GB per OS, an AVD snapshot ~1 GB). Callers pass
  `cache-save: ${{ github.event_name != 'pull_request' }}` so the default
  branch is the one warm source everyone reads; the defaults keep the old
  save-always behaviour for callers that pass nothing.
- `android-emulator` no longer caches or restores an AVD snapshot on
  Windows: the first warm Windows row (emulator 37.1.11, WHPX) loaded the
  snapshot and then never answered adb for the whole 600 s boot wait, while
  the same row cold-boots fine. Windows cold-boots every run (~5 min, green)
  until the resume is root-caused; Linux/macOS warm boots are unchanged.
- Added the `cache-cleanup.yml` reusable workflow: on `pull_request:
  closed` it deletes every cache entry on the PR's merge ref, so dead
  archives never push live default-branch caches out of the quota.
  Owner-guarded; skipped for fork PRs (read-only token).

## 2.4.2

- Fixed the `android-emulator` AVD snapshot cache key never carrying the
  emulator version on Linux and macOS. The version was read before the
  snapshot step installed the emulator, so the key was
  `avd-<os>-<arch>-<api>-emunot-installed` on every run: a runner-image
  emulator bump could not roll the key, the incompatible snapshot failed to
  load, the emulator cold-booted (the ~5 min the cache exists to avoid) and
  re-saved under the same key, forever. The version step now installs
  `emulator` + `platform-tools` first (idempotent) and fails loudly if a
  version still cannot be read, instead of keying on a constant.

## 2.4.1

- Fixed the `action-refs` job failing on every run that had no `pinact` changes
  to make — which, since 2.4.0 shipped, has been almost every run. The staging
  loop ended in `[ -n "$f" ] && git add -- "$f"`, so on the blank line an empty
  `PINNED_FILES` contributes, the test is false, `&&` short-circuits to exit 1,
  and that becomes the loop's status. The loop runs inside a pipeline, so under
  `set -e -o pipefail` the step died before it could commit, push, or update the
  PR. The sweep itself had already rewritten the files correctly every time; only
  the staging step fell over. Consumers saw a red daily radar and an action-refs
  PR frozen at whatever commit the last run with pin changes produced.
- Bumped pinned tools: fvm 4.1.2 → 4.3.0, zizmor 1.28.0 → 1.29.0, pinact
  4.1.0 → 4.1.1, Chrome 151 → 152.
- Bumped pinned actions: checkout v7.0.1, labeler v7.0.0, setup-java v5.7.0,
  stale v11.0.0.

## 2.4.0

- The opt-in composite sweep now owns **every** action `uses:` ref, not just the
  composite blind spot — renamed `composite-refs` → `action-refs`. It sweeps
  every whuppi/ci ref (workflows + composites, uniform) to the latest release AND
  pins every third-party action (workflows AND composites) to the latest SHA via
  `pinact`. No more split between Dependabot and a sweep across workflow-vs-composite.
- This leaves Dependabot owning **only pub deps**. Consumers drop the whole
  `github-actions` ecosystem from `dependabot.yml` (not just `whuppi/ci*`), keep
  `sweepActions: true` + `CI_ACTIONS_TOKEN`, and get one PR for all action bumps.
- The label/branch changed with the rename (`upgrade-action-refs` /
  `chore/action-refs`); a consumer on 2.3.0's short-lived `composite-refs` shape
  just re-points its wrapper.

## 2.3.0

- Reverted Renovate (added in 2.2.0). Deleted the reusable `renovate.yml`. The
  self-hosted Renovate machine — a dashboard issue, a per-consumer `renovate.json5`,
  a status-check/token-scope surface — was far more than the one gap that
  actually bit us: composite `action.yml` refs Dependabot can't see
  ([dependabot-core#6704](https://github.com/dependabot/dependabot-core/issues/6704)).
- Closed that gap in the existing radar instead. New opt-in `composite-refs` job
  in the reusable `upgrade-check.yml`: sweeps every whuppi/ci ref across `.github`
  (workflows AND composites) to the latest release — uniform, so the pin never
  splits — and pins third-party actions inside composites to the latest SHA via
  `pinact`. Dependabot keeps pub deps + third-party actions in workflow files;
  the two never overlap. A consumer opts in with `sweepActions: true` +
  `CI_ACTIONS_TOKEN` and adds `whuppi/ci*` to its Dependabot `ignore`.
- Added `pinact` to the pinned tool supply chain (`PINACT_VERSION`), owned by
  `self-upgrade.yml` like actionlint/zizmor.
- Renamed the org secret `RENOVATE_TOKEN` → `CI_ACTIONS_TOKEN` (same
  Workflows-scope PAT; `GITHUB_TOKEN` still can't write `.github/workflows/`).
  `secrets.sh`'s `org` scope stays — it's generic.

## 2.2.0

- Added a reusable `renovate.yml` — self-hosted Renovate that each consumer calls
  from a thin wrapper (same shape as `upgrade-check.yml`), running against the
  calling repo. It reads composite `action.yml`
  ([dependabot-core#6704](https://github.com/dependabot/dependabot-core/issues/6704)
  blind spot), so it keeps whuppi/ci refs uniform and bumps third-party actions
  hidden in composites. Needs a `RENOVATE_TOKEN` org secret (Contents + Workflows +
  Pull-requests + Issues: write) — Renovate must write `.github/workflows/`, which
  `GITHUB_TOKEN` can't.
- `secrets.sh` gained an `org` scope for org-wide secrets (`set org/KEY`).
- Removed the `whuppi-ci-refs` job from `upgrade-check.yml`. Renovate replaces it:
  the sweep needed a Workflows-scope token `GITHUB_TOKEN` couldn't provide, and
  Renovate reads composites natively. Consumers migrate to the `renovate.yml`
  wrapper and drop their Dependabot `github-actions` + `pub` config.

## 2.1.0

- Added a `whuppi-ci-refs` job to the reusable `upgrade-check.yml`. It sweeps
  every `whuppi/ci/…@vX.Y.Z` ref across a consumer's `.github` (workflow files
  and vendored composite `action.yml`s alike) to the latest release, in one
  reviewed PR. Dependabot's github-actions updater never reads `uses:` refs
  inside composite actions
  ([dependabot-core#6704](https://github.com/dependabot/dependabot-core/issues/6704),
  open), so a grouped bump moved only the workflow refs and split the pin, which
  `pin-availability` then rejected. The new job owns that bump and keeps the pin
  uniform by construction. Consumers drop `whuppi/ci*` from their Dependabot
  `github-actions` group.

## 2.0.5

- Bumped the Chrome-for-testing pin to 150.0.7871.115 (with chromedriver),
  sha256s recomputed from the upstream release assets and re-verified by
  `fetch_verified`. The CDN prunes old versions, so consumers on the stale
  pin would start 404ing on web-test downloads.

## 2.0.4

- Fixed `--stamp-changelog` crashing on a package's first-ever release.
  `get_published_versions` piped pub.dev's response straight into jq; for a
  never-published package pub.dev returns 404 with an XML body, jq exits 5,
  and pipefail killed the publish job (device_io's first publish). A 404 now
  means "zero published versions" — the legitimate first-release state —
  while any other non-200 still fails loudly, since treating pub.dev
  downtime as "nothing published" would misfile real published versions
  under the unpublished collapsible.

## 2.0.3

- The 2.0.2 mention escape didn't actually work: GitHub decodes HTML
  entities before scanning release notes for mentions, so `&#64;immutable`
  still credited the `immutable` org as a release contributor. Commit-list
  `@word` tokens are now wrapped in code spans instead — GitHub never
  mention-parses code — which also reads better, since these tokens are
  code annotations in the first place.

## 2.0.2

- Release notes no longer mention-bomb strangers. The auto-generated commits
  collapsible embedded commit subjects verbatim, so a subject containing a
  bare `@word` (`@immutable`, `@override`, ...) became a GitHub mention and
  credited that account as a release contributor — device_io's first release
  listed the `immutable` org. Commit-list `@`s are now escaped as `&#64;`,
  which renders the same and mentions nobody.

## 2.0.1

- Fixed the `release-tool` action swallowing every output release.sh writes.
  The v2.0.0 move from a workspace checkout to a composite action lost the
  output plumbing: composite actions only expose inner-step outputs through an
  explicit `outputs:` mapping, and the action had none. The gate would decide
  `should_run=true`, the caller's `steps.<id>.outputs.should_run` read back
  empty, and every downstream job (discover, git-install-note, publish)
  skipped — a release run that goes green while releasing nothing. The action
  now maps `should_run`, `version`, `tag`, and `has_release` outward.

## 2.0.0

Two gate changes. **MAJOR**: a consumer must update its Makefile to adopt.

- Added `tool/verify_web_gate.sh`, the shared dual-compiler web gate. It compiles
  a consumer's example under both `flutter build web` (dart2js) and `--wasm`
  (dart2wasm). The two compilers have different type models, so js-interop code
  dart2js accepts (a non-exhaustive JSAny switch, an unsound interop cast)
  dart2wasm can reject, and nothing else in the toolchain compiles wasm (the
  analyzer and dart2js use the JS model; pana's wasm tag is an import heuristic).
  A JS-only build is a false green. Registered in `stamped-files.txt`.
- The stamped gates no longer default their SDK/config env vars. A
  `${VAR:-fvm dart}` fallback silently diverges a laptop from CI, so
  `analyze_core`, `platforms_gate`, and `verify_web_gate` now require
  `DART` / `FLUTTER` / `EXPECTED_PLATFORMS` and fail loud if unset. The one
  default lives in the consumer's Makefile, which passes them explicitly.

Adopting: re-stamp all gates, pass `EXPECTED_PLATFORMS` from `make platforms`,
and wire `make verify-web` to the new gate.

## 1.0.8

Hardens the stamp quadrant — the one place local-shared files can drift, and
where this cluster's mistakes came from:

- Added `tool/stamped-files.txt`, the manifest of tool/ gates stamped verbatim
  into consumers (analyze_core, lint_shell, platforms_gate) — the single source
  of truth for "what is stamped", read by the workspace stamper and the guard
  below.
- pr-checks' workflow-lint now fails a consumer PR whose stamped gate drifted
  from the whuppi/ci version it pins. Content drift is caught in CI, not by
  hand. Skipped on whuppi/ci itself (the canonical can't drift from itself). On
  adopting this version a consumer must re-stamp its gates, or the check flags
  the mismatch.
- The three stamped gates now carry one standardized `do not edit` header naming
  the canonical and the re-stamp rule.

## 1.0.7

Additive + internal — a new shared script plus two internal cleanups, no change
to any existing action or workflow contract, so a consumer already pinned gets
a no-op Dependabot bump until it adopts the script:

- Added `tool/platforms_gate.sh`, the shared pub.dev platform-support gate:
  runs pana pinned to `PANA_VERSION` on a lean snapshot and fails if any
  expected platform drops. Packages stamp it into their own `tool/` and call it
  from `make platforms`, so the gate stops being reimplemented per repo.
- `tool/lint_shell.sh` no longer sources `lib.sh` (it used none of its helpers)
  — self-contained now, so it stamps into a package cleanly without dragging
  `lib.sh` along.
- `self-upgrade.yml`: the pin-bump PR body no longer names specific assets
  (which over-claimed when only one moved); it points at the diff instead.

## 1.0.6

Additive — a new shared script, no change to any existing action or workflow
contract, so a consumer already pinned gets a no-op Dependabot bump until it
adopts the script:

- Added `tool/analyze_core.sh`, the shared Dart static-analysis gate: a
  suppression-comment ban plus `dart analyze --fatal-infos` over the package's
  source and its example. Packages stamp it verbatim into their own `tool/`
  and call it from `make analyze`, so analyzer strictness — an INFO like
  `deprecated_member_use` failing the build the same as an error — can never
  drift between consumers again.

## 1.0.5

Internal fix — no change to the caller / Makefile contract, so consumers get a
no-op Dependabot bump. But Windows CI now builds Flutter plugins that ship
Kotlin sources (file_picker, etc.) correctly:

- The `fvm` capability pins `PUB_CACHE` to the workspace drive on Windows
  runners. GitHub checks out on `D:` while pub's default cache sits on `C:`,
  and Kotlin's incremental compiler calls `File.relativeTo` across the two
  drive roots — it throws `this and base files have different roots` and fails
  `assembleDebug` / `assembleRelease` for any plugin carrying Kotlin sources
  ([flutter/flutter#105395](https://github.com/flutter/flutter/issues/105395), [flutter/flutter#88234](https://github.com/flutter/flutter/issues/88234), [flutter/flutter#136160](https://github.com/flutter/flutter/issues/136160)). Pinning the cache to the checkout
  drive gives plugin sources and build output one shared root. The pub-cache
  cache-key path follows the same drive so caching still hits on Windows.

## 1.0.4

Supply-chain pin bump — no change to the caller / Makefile contract, so
consumers get a no-op Dependabot bump:

- Chrome-for-Testing bumped `150.0.7871.24` → `150.0.7871.46` (Chrome's ~4-week
  Stable cadence); the Chrome + ChromeDriver sha256s across Linux/macOS/Windows
  were recomputed and re-verified. Chrome's CDN prunes old versions, so a stale
  pin eventually 404s the download — keeping it fresh keeps the `chrome`
  capability working for every consumer.

## 1.0.3

Internal only — no change to the caller / Makefile contract, so consumers get
a no-op Dependabot bump:

- ci now releases itself through the shared `release.sh` (the same engine
  consumers run via the release-tool action); `self_release.sh` is deleted.
  The internal-ref freeze became the `release_stamp_tree` hook in
  `tool/ci/release_hooks.sh` — the same per-repo extension mechanism
  pdf_manipulator uses for asset hashing. ci release notes now carry the same
  commits-since-last-release collapsible as every consumer release.
- `release.sh`: `release_stamp_tree` hook point in `--discover`; runs on
  repos without a `pubspec.yaml` (title falls back to the repo slug, version
  stamp skips, pub.dev-only modes refuse); the `main` branch maps to the
  stable changelog lane; release commits use a per-commit bot identity
  (`git -c`) instead of persisting it into the repo config.

## 1.0.2

Internal only — no change to the caller / Makefile contract, so consumers get a
no-op Dependabot bump:

- Auto-release: `self-release.yml` cuts the tag on a changelog-PR merge, via a
  `RELEASE_TOKEN` fine-grained PAT (the stamp commit edits workflow files, which
  the default token can't push). `make release` stays as a manual fallback.
- Deploy secrets tooling (`deploy/.deploy/secrets.sh`) for the `release`
  environment.
- Canonical `.gitignore` stamped.
- Release stamp is now block-aware: every `whuppi/ci` checkout `ref` is frozen
  to the tag (previously a checkout missing a marker comment could leak
  `ref: main` into the release — a consumer's pinned `pr-checks` then pulled
  `main`'s tool scripts). The stamp self-verifies no `@main` / `ref: main`
  survives.
- Release stamp identity is applied per-commit (`git -c`), never persisted to
  the repo config — a local `make release` no longer re-authors the
  maintainer's later commits as the bot.

## 1.0.1

- fvm capability now runs `flutter pub get` after installing the SDK, so
  every make target runs against a resolved package. Fixes a cold-cache flake
  where a bare `dart analyze` (no `.dart_tool`) couldn't resolve dependency
  types and `strict-inference` flooded with spurious "can't infer" failures.

## 1.0.0

Initial release — shared CI for whuppi's Flutter/Dart package repos:

- Reusable workflows: pr-checks, triage, auto-close, labels, retry,
  upgrade-check, release.
- Composite actions: make-target + its capabilities, release-tool,
  matrix-filter, debug-ssh.
- Pinned, sha256-verified tool supply chain (`tool/versions.env`) with its own
  daily upgrade radar, and versioned releases via internal-ref stamping.
