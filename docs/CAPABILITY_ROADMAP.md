# Capability Roadmap

What the shared CI covers, what stays with the consumer on purpose, and what is
planned. Statuses: **DONE**, **PLANNED**, **WONT_DO** (with the reason). A row
that works for whuppi repositories only says so; the README table "Using this
outside whuppi" has the short version.

---

## Reusable workflows

| What | Status | Notes |
|---|---|---|
| PR quality gates (title, promotion, changelog, workflow+shell lint) | DONE | `pr-checks.yml`; consumer commit-types override wins over the shared list |
| Issue/PR triage (label, assign, revoke the `test-` labels, dependabot notice) | DONE | `triage.yml`; its privileged jobs never run in a fork; it assigns no one unless the caller passes `assignee` |
| Fix-released lifecycle | DONE | `auto-close.yml`; `fix-released` stays only when a maintainer's or a bot's comment names a stable release, the window is the `days-before-reminder` and `days-after-reminder` inputs (4 and 3), a `keep open` line reopens and sets `kept-open`; it mentions no one unless the caller passes `maintainers-mention` |
| Label sync to the stamped `tool/labels.json` and a package's own `labels.extra.json` | DONE | `labels.yml`; never in a fork |
| One auto-retry of failed runs | DONE | `retry.yml`; never in a fork. A failed job is run once more, a job that passed its `timeout-minutes` counts as failed (its annotation says so), and a job GitHub never gave a machine is run again up to four attempts |
| A record of every failure the retry absorbed | DONE | `absorbed-failures.yml` + `tool/ci/absorbed_failures.sh`: weekly, from the Actions API, one issue per repo under the absorbed ledger's label (`ledger-absorbed`); never part of the privileged retry. The same run prints `tool/ci/timeout_report.sh`: each job's limit beside its slowest successful run |
| Consumer Flutter-SDK + lockfile refresh PRs | DONE | `upgrade-check.yml`; `upgrade-sdk` / `upgrade-locks` labels |
| A consumer's pinned versions, raised by one shared job | DONE | `upgrade-check.yml` with `pins: true`: `actions/shared-pins` raises the pins every package shares (pana, MDN's compat data, the commit of Flutter's platforms file), then the package's own `tool/ci/upgrade.sh` runs when it has one, then the support lock and the generated files are made again; one draft pull request under `upgrade-pins` |
| Package release: gate → discover → git-note → publish | DONE | `release.yml`, built on `release-tool`; no-binary packages only |
| Compile/upload jobs for binary-shipping packages | WONT_DO | Reusable workflows can't interleave caller jobs between callee jobs; a binary shipper authors its own workflow around the same `release-tool` steps (pdf_manipulator is the reference) |
| No logic in a workflow | DONE | Every `run:` block of every workflow is a short call of a script in `tool/ci/` with its test; `tool/lint_workflows.sh` reads every workflow. `upgrade-check.yml` makes each upgrade pull request through `actions/upgrade-pr` |
| This repository's pull requests through `pr-checks.yml` | DONE | `self-pr-checks.yml`; on this repository the reusable workflow reads the pull request's own scripts. Its changelog steps run `main`'s release tool, since a reusable workflow cannot name a local action of its caller; the pull request's own is tested by `tool/ci/release_gate_test.sh` |
| Usable by any owner | DONE | Privileged jobs never run in a fork, no person is a default, `tool/stamp.sh` copies the stamped files, and the Mac runner (`mac-runner/`) names no owner and needs `--org`. A fork that releases itself is not promised: the internal references name `whuppi/ci` on purpose |
| Everything a Linux floor needs, inside `linux-vm` | DONE | Chrome, the floor Chrome, Firefox, the floor SDK, a virtual display, FAT, exFAT through the FUSE driver of the 5.4 kernel's users, and Rust built in the machine. Java, the emulator, a prebuilt artifact, the Gradle, Xcode and CocoaPods caches, Safari and the iOS simulator stay refused: they are Android, iOS and macOS work, and the machine states a Linux floor |

## Composite actions

| What | Status | Notes |
|---|---|---|
| make-target orchestrator + capability set-up | DONE | `setup` then `run`; fvm always; java/chrome/firefox/safari/displays/linux-packages/hw-accel/caches/android-emulator/ios-simulator/free-disk-space/rust/prebuilt/fat-volume on demand |
| Safari for a test run | DONE | `capabilities/safari`: macOS only; switches remote automation on (`safaridriver --enable`), which a test program that drives Safari through `safaridriver` needs, and prints the versions |
| Firefox for a test run | DONE | `capabilities/firefox`: a pinned Firefox and geckodriver, sha256-verified, on Linux, macOS and Windows, with `navigator.storage.persist()`'s prompt answered through a policy file, so a test of it ends. `install_firefox.sh` holds the logic and has an offline test |
| apt installs that leave a slow mirror | DONE | `tool/ci/apt_install.sh`, behind `linux-packages`, `headless-display` and `debug-ssh`: a time limit on the index and on the download, then the next mirror of the runner's list |
| iOS launch that loses Flutter's VM-service line | DONE | `ios-simulator/launch_watchdog.sh`, named by the `ios-simulator` capability's output and applied by `make-target`: a launch that sits at "Waiting for VM Service port" for 120 seconds is ended and started again, twice at most; a run that ends by itself is never retried |
| Android emulator with teardown watchdog + JSON reconciler | DONE | `report-json` input, default `test-results/int-android.json` |
| Shared release script runner | DONE | `release-tool` — action-cache execution, Dependabot-bumpable |
| Full-test row gating | DONE | `run-classes` answers which classes a run takes, once, and each rows job gates on it whole |
| SSH debugging tunnel | DONE | `debug-ssh` (bore, key-only) |
| GHCR-backed cache (`registry-cache`) + retention | DONE | pinned `oras`; `backend: ghcr` on gradle-cache / fvm / android-emulator; `registry-cache-prune.yml`. Free + uncapped for public repos — the way past the 10 GB Actions-cache quota without paying |
| Cache save gating + PR cache cleanup | DONE | `cache-save` on make-target (forwarded to gradle/pods/xcode/AVD caches); `cache-cleanup.yml` on `pull_request: closed` (never in a fork, like `registry-cache-prune.yml`). PR refs read the default branch's warm caches and write nothing; the default branch is the one warm source |
| Rust toolchain and caches for a native engine | DONE | `capabilities/rust`, behind `rust: true`: the caller's `RUST_VERSION`, one cargo target directory, rust-cache, an engine-artifacts archive and an optional target archive on ghcr; the vendored crates are the `rust-vendor-paths` input |
| An artifact built from vendored source | DONE | `capabilities/prebuilt`, behind `prebuilt: true`: restored from a cache keyed by the source's revisions and the files that shape it, built by make targets when the cache did not bring it; no restore-keys, on purpose |
| The CocoaPods cache of an example app | DONE | `capabilities/pods-cache`, behind `pods-cache: true`, and its own `target: ios` (the default) or `macos`: the folder cached is `example/<target>/Pods` and the key is that folder's `Podfile.lock`, so an app whose pods were never resolved is refused instead of sharing one empty key. Two `macos-15` jobs of self-check prove the round trip on a real CocoaPods install. `actions/setup` passes no target, so a row caches the iOS example until a row key asks for macOS |
| A time limit at every level | DONE | A wait in a script, a walked value, the row's make target and the job each have a limit, and the inner one names what hung: every check of a model states `timeout`, `actions/run` ends a hung target as a named failure on every path, the job's `timeout-minutes` is the last guard, and a walk row's timeout is computed from its per-value limits. The lints refuse a job, a check or a wait without one. `docs/ARCHITECTURE.md`, "Time limits" |
| A row handed over whole | DONE | `row` on `make-target`, `setup` and `run`; `tool/ci/resolve_row.sh` against `tool/row_keys.txt`; an unknown key fails the step |
| make-target proven on a pull request of this repository | DONE | Two `self-check.yml` jobs run a row through `make-target` with the pull request's own code, on the host and inside `linux-vm`: `tool/ci/local_refs.sh` turns the `@main` refs of a second checkout into local paths first |
| Row classes | DONE | the model gives each row a class — base, portability, pair-wise, ahead — and `run-classes` decides which classes a run takes |
| A FAT32 or exFAT volume for a test | DONE | `capabilities/fat-volume`, behind `fat-volume: fat` or `exfat`, on Linux, macOS and Windows; the run reads the folder from `FAT_VOLUME_PATH` |
| Every iOS simulator runtime a hosted Mac can run | DONE | `capabilities/ios-simulator` with `runtime:` empty, `newest`, or a version of `runtimes.txt` (15.2 to 26.5). iOS 15 is Apple's public simulator package, pinned and sha256-verified, installed by `install_runtime.sh` (expand, install location, flatten, install: the steps the `xcodes` tool takes); 16.0 and later come by `xcodebuild -downloadPlatform`, which needs no Apple sign-in on a hosted Mac. Self-check runs one row on the newest runtime on every pull request, and one row per walk of the table — one per major — on a run that takes the pair-wise class: the monthly run and a pull request labelled `test-pair-wise` or `test-all`. `macos-15` is marked scarce in the model (GitHub's hosted macOS arm64 shortage since 2 November 2026, actions/runner-images#15291, community discussion 211885), so the walk rows run one machine at a time. `xcrun simctl runtime delete` of an iOS 18 or later runtime can leave the version's MobileAsset on disk; the hosted images run with System Integrity Protection off, so `boot_runtimes.sh` lists the folders of each root of `reclaim_roots.txt` (the `<hash>.asset` folders and the dyld cache a first boot writes) before each install and, after the delete, removes each new one, and the disk comes back between the versions of a walk. The daily upgrade job compares the table with Apple's index in both directions |
| Every Android level the emulator has an image for | DONE | `capabilities/android-emulator` boots API levels 21 to 37.0; `levels.txt` is the list, with each level's image kind. Self-check runs one row per level: the base levels of the table on every pull request, its pair-wise levels on a run that takes that class, each on a runner of its own. The support model reads `levels.txt` itself (`values_from`), so the rows are the table's levels in the table's classes |
| A row inside an old Linux, under KVM | DONE | `capabilities/linux-vm`, behind `linux-vm: ubuntu-20.04`: a pinned Ubuntu 20.04 cloud image (kernel 5.4, glibc 2.31) booted on a Linux runner; `run_row_in_vm.sh` copies the runner's Flutter SDK and the package in, installs `linux-packages` in the guest, runs the same run script, and brings `test-results/` back. `run_in_vm.sh` runs any one command in it |

## Supply chain + release model

| What | Status | Notes |
|---|---|---|
| Pinned, sha256-verified tool downloads | DONE | `versions.env` + `fetch_verified.sh`; single-writer `set_kv` |
| Daily pin upgrade with repoint alarm | DONE | `self-upgrade.yml` |
| A large pinned file, watched without a daily download | DONE | `large_asset_urls` in `tool/ci/upgrade.sh`: the Ubuntu 20.04 image of `linux-vm` gets a HEAD request each day; its sha256 is verified at every boot. Nothing raises it: 20.04 has left standard support |
| The makers' tables behind a support lock, fetched by pin | DONE | `tool/support_matrix/lock.sh` (stamped): Flutter's platforms file and MDN's compat data through `fetch_verified.sh`, then the tool's `lock` |
| Immutable versioned releases with internal-ref stamping | DONE | `self-release.yml` (auto) runs the shared `release.sh` + the `release_stamp_tree` hook (`release_hooks.sh`); `make release` manual fallback; guarded by self-check |
| Grouped consumer upgrade PRs | DONE | each consumer's Dependabot `whuppi-ci` group (pattern `whuppi/ci*`) |
| Canonical git hooks + commit-types, stamped to consumers | DONE | `hooks/` + whuppi's private stamp-hooks script; another owner copies the hooks by hand (the `tool/` files have `tool/stamp.sh`) |
| Stamped gates, drift-guarded to consumers | DONE | `tool/*.sh` in `stamped-files.txt` (`analyze_core`, `lint_shell`, `platforms_gate`, `verify_web_gate`, `verify_web_gate_dart`, `upgrade_pana`, `check_changelog_shape`); pr-checks fails a consumer whose stamped copy drifts from the pinned version; `tool/stamp.sh` (stamped, it stamps itself) copies them from the tag a package pins, and `--check` shows the drift |
| A package's support model, computed and generated | DONE | `tool/support_matrix/` (stamped): cells, verdicts, rows, the floor from the package's own outside calls, `docs/SUPPORT.md`, the README block and the workflow matrix blocks; `tool/support_matrix/README.md` |
| A floor is computed, never typed | DONE | The support tool takes a range's floor from the package's own calls and from what the compiled program needs (`needs`), and refuses a maker's `Latest N`. `tool/sdk_floor.sh` (stamped) finds a package's SDK floor by running its gate with each older Dart release |
| Floor builds as rows | DONE | Chrome older than Chrome for Testing from the Chromium snapshots (`CHROME_FLOOR_POSITION` and per-platform positions), Firefox from Mozilla's archive, and the package's floor SDK beside the pinned one (`fvm-floor`). Rows of this repository: `check-chrome-floor`, `check-firefox-floor`, `check-sdk-floor` |
| A suite in a phone's browser | DONE | `tool/phone_browser.sh` (stamped) opens the page of `dart test` in Safari of the booted iOS simulator, and in Chrome and Firefox of the booted Android emulator. Rows of this repository: `check-phone-browser` on the newest iOS runtime and on iOS 15.4, and both Android browsers at API 37.0 |
| Linux on arm64 | DONE | fvm is pinned for `ubuntu-24.04-arm`, and `check-row` runs there |
| A pin is a default | DONE | `tool/pins.sh` (stamped): the environment wins over `tool/versions.env`, so one run can try another version |
| One word per thing | DONE | `tool/words_guard.sh` + `tool/words.tsv` (stamped); runs on this repository in `make check` |
| Dual-compiler web gate (dart2js + dart2wasm) | DONE | `verify_web_gate.sh`; a consumer's `verify-web` compiles the example under both, so a wasm-only break (non-exhaustive JSAny switch, unsound interop `as`) fails at PR time — pana's wasm tag is an import heuristic, not a compile |
| Org-level community defaults | DONE | `whuppi/.github` holds the code of conduct, accessibility page, contributing guide and issue and pull request templates; a repo with its own file keeps it |
| Moving major tag (`@v1`) | WONT_DO | A moving tag updates every consumer at once, untested — the exact failure the versioned model exists to prevent |
| The iOS 15.6 simulator runtime, for Safari's floor | WONT_DO | Apple published no 15.6 simulator: its index of simulator downloads lists 15.0, 15.2, 15.4 and 15.5. The nearest runtime, 15.5, runs: see the row for the iOS runtimes |
| The iOS 15.0 simulator runtime | WONT_DO | Apple's package installs and macOS 15 refuses it: "The iOS 15.0 simulator runtime is not supported on hosts after macOS 14.99.0." `macos-15` is the oldest hosted image. 15.2, 15.4 and 15.5 run |

## Planned

| What | Status | Notes |
|---|---|---|
| Chrome inside `linux-vm` | DONE | `guest_setup.sh` installs the pinned browser and the row names Ubuntu 20.04's browser libraries in `linux-packages` |
| Rust inside `linux-vm` | DONE | `guest_setup.sh` installs hash-verified rustup-init and the caller's toolchain; the Rust row builds and runs a hello crate in the guest without cargo caches |
| exFAT inside `linux-vm` | DONE | `fat-volume` uses the kernel driver when available and falls back to Ubuntu 20.04's `exfat-fuse` and `exfat-utils` on kernel 5.4 |
| A floor SDK inside `linux-vm` | DONE | The host's fvm capability installs the floor SDK into the SDK cache, which `run_row_in_vm.sh` copies into the guest at the same path, so `FVM_FLOOR_DART` and `FVM_FLOOR_FLUTTER` run there |
| A capability's results for a make target | DONE | `write_result` of `tool/ci/capability_lib.sh` puts each result of a script under `actions/capabilities/` into the run's env file as `<FOLDER>_<KEY>` (`IOS_SIMULATOR_UDID`, `RUST_CACHE_HIT`, `PREBUILT_CACHE_HIT`, `ANDROID_EMULATOR_LEVEL`, `FAT_VOLUME_PATH`), which `actions/run` sources before the target and copies into a `linux-vm` guest. A result of several lines reaches the step output alone, and one key holds the last answer of that capability. `rust` answers `cache-hit` and names its settings file `env-file`, `prebuilt` answers through its build step, `android-emulator` names the level and the image it chose, and the runner image's version became `runner-image` so the emulator's own version keeps its name |
| The iOS runtimes as walked rows | DONE | `tool/support.yaml` marks `macos-15` scarce and the runtime table walks by its `major` column: one row per major, `make check-ios-runtimes RUNTIMES=<versions>` walking that walk with `boot_runtimes.sh`, in the pair-wise class, and the walk rows sitting in `matrix-<class>-one-at-a-time` blocks whose jobs hold `strategy.max-parallel: 1`. `runtimes_test.sh` holds every line's major to its version's first number and the walks to adjacent lines; the support tool refuses a split or mixed walk (`walk-gap`, `walk-mixed-class`). The newest runtime stays one base row (`make check-ios-simulator`), the Android levels one row each on the plentiful Ubuntu runner, and the class's rows job runs when the classes job says the run takes that class |
| Shared pana platform-gate | DONE | `tool/platforms_gate.sh` (stamped) reads the platforms a package claims from its pubspec `platforms:`, runs the pinned pana on a copy without that block so pana infers them from the imports, and fails naming a claimed platform the code does not support; path dependencies are rewritten in the copy |
| AGENTS.md placeholder data freshness check | DONE | whuppi's stamper has a `--check` mode that fails on a stale AGENTS.md, run by the workspace's own gate; nothing here changes for another owner |
