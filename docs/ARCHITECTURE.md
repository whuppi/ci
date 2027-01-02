# whuppi/ci — Architecture

How the shared CI is put together: what lives where, how a package consumes it, how a release reaches a package, and how this repository tests itself. For what you can use and how to start, read the [README](../README.md). Parts that only whuppi can do are marked as such.

The principle behind every table here: **a table in ci describes ci.** A fact that a package's code needs lives in the package, or comes from the vendor's own file at a pin that the package holds and ci fetches.

## Where each thing lives

Everything in a repository answers one question, and the answer decides where it sits and how it is shared:

> **Does a human run this locally, or does only CI run it?**

```
                 RUN LOCALLY (via make)          CI-ONLY
                 ──────────────────────          ─────────────────────
 SHARED          fetched .sh                     referenced @v
 (whuppi/ci       analyze_core, lint_shell,       reusable workflows,
  is the truth)   platforms_gate                  row, capabilities,
                  fetched by ci_tool.sh →          release-tool, plan
                  one pin; cannot drift            uses: whuppi/ci/…@v; can't drift

 SPECIFIC        owned tool/*.sh + Makefile       owned .github/workflows +
 (the repo        the build, tests, fixtures      tool/ci/*.sh (release_hooks,
  is the truth)                                    the upgrade job, reconcilers)
```

- **CI-only and shared: reference `@v`.** GitHub delivers it and nothing is copied, so it cannot drift. This is most of whuppi/ci (see *Two consumption mechanisms* and *The release surface*).
- **Local and shared: fetch by pin.** A `make` target cannot call a reusable workflow, so a shared check that runs locally has to be a file on the machine. It is not committed to the package: `tool/ci_tool.sh` fetches the release the workflows pin into a git-ignored folder, so a package's tools and its pin move together.
- **Specific: own it** (see *What stays repository-side*).

The folder names carry a boundary:

- **`tool/`** holds what a repository runs through make, fetched with the release it pins: the checks and helpers, `versions.env`, `fetch_verified.sh`, and the wrapper `ci_tool.sh` that fetches them. Every downloaded binary goes through `fetch_verified.sh`, which fails closed unless the bytes match the sha256 pinned in `versions.env`.
- **`tool/ci/`** holds this repository's own scripts (release_hooks, the upgrade job, the emulator reconciler, the action rules, the shared library `lib.sh`), which a make target or an action may call. A repository never gets one as a file: it runs from the checkout or the action.

### How a package runs a tool

A package never holds a copy of a tool. It runs it through `tool/ci_tool.sh`, the one file it commits, which is the same bytes in every package at a release:

- `bash tool/ci_tool.sh <tool path> [args…]` runs the tool named by its path in this repository's tree (`tool/lint_shell.sh`, `tool/ci/check_title.sh`). The tree is the one of the release the package's workflows pin: the ref after `@` in every `uses: whuppi/ci/…@<ref>` line of `.github/workflows/`, which must all agree. `main` is refused, since a moving ref is not a pin.
- `bash tool/ci_tool.sh --root` prints the absolute path of that tree and nothing else on stdout, fetched first exactly as a tool run fetches it. Use it for what is not a shell tool the wrapper runs: a Dart tool, run with the package's own Dart (`dart run "$(bash tool/ci_tool.sh --root)/tool/support_matrix/bin/support_matrix.dart"`), or a program a test config names on PATH, which the package puts there itself.
- The tree is fetched once into `.ci-tool/<ref>/` in the package, a folder git and the analyzer ignore, and the commit the tag resolved to is recorded in `.ci-tool/<ref>/.commit`. A later run with the folder present makes no connection. `CI_TOOL_REFRESH=1` fetches the tag again and refuses it when it now resolves to another commit, naming both. A fresh clone has no record to compare with: it takes the tag's current commit and records it. The fetch is shallow, and git ends it when it moves no bytes for `CI_TOOL_STALL_LIMIT` seconds (default 60); a slow fetch that still moves is not stopped, and the job's own timeout is the outer backstop. A missing ref, a failed fetch or a tool path that does not exist stops the run and names it.
- The tag is the trust anchor: the same tag the workflows' `uses:` lines already trust. The wrapper fetches it from whuppi/ci, unless `CI_TOOL_URL` names another repository for a test.
- In CI, `actions/row-run` sets `CI_TOOL_ROOT` to the action's own checkout, so the rows run the tools of the action that started them and fetch nothing. `CI_TOOL_ROOT` set in any run names the tree to use instead.
- `pr-checks.yml` fails a pull request whose `tool/ci_tool.sh` differs from the file at the pinned release (`tool/ci/check_ci_tool.sh`); the pull request that sweeps a package to a new release (`upgrade-check.yml` with `sweepActions`) replaces the wrapper with the new tag's in the same commit, and a package that moves its pin by hand copies it with the line `check_ci_tool.sh` prints.
- The git hooks are not files of a package: `tool/ci/install_hooks.sh` installs them into the clone, and each calls its tool (`check_commit_msg.sh`, `check_tracked.sh --staged`) through `tool/ci_tool.sh`. `tool/commit-types.txt` holds the commit types. A package reads it from the release it pins and keeps its own file only to override it.

Prefer reference over fetch: fetch only what must run locally. A CI-only piece is a workflow or an action referenced `@v`.

Two tools are helpers of a browser row, not gates of the source. `tool/web_report_check.dart` fails a row whose suites ran in another browser or in which no test passed. `tool/web_driver.sh` starts the WebDriver server of a browser, runs a command and stops the server. A package's Makefile calls them through `tool/ci_tool.sh`, locally and in CI alike.

Two more tools serve a package's floors. `tool/phone_browser.sh` runs a suite of `dart test` in the browser of a phone: `dart test` starts a browser as a program and hands it the address of its page, so the script stands in for that program, opens the address in the phone's browser, and closes that browser when the test program ends it. The phones are Safari of the booted iOS simulator, and Chrome and Firefox of the booted Android emulator, where the page is opened by an intent and the port is forwarded with `adb reverse`. A package names it as the program of a platform in its `dart_test.yaml` (`define_platforms`), and the row asks for `ios-simulator: true`, or for the emulator with `android-emulator-image: google_apis` (the image that carries Chrome) or `android-emulator-firefox: true` (a pinned Firefox for Android; Mozilla publishes no checksum for it, so the pin is this repository's own hash of the file). `tool/sdk_floor.sh` finds the oldest Dart a package passes with: it runs the command it is given with each older stable release, in a copy of the package whose lower bound is moved, and names the first release that fails with its output.

### Floors

A package states floors, and a row runs at each. The floor's build is the package's own pin, in its `tool/versions.env`, and the row's key asks for it:

| Floor | Row key | The package pins | The make target gets |
|---|---|---|---|
| Chrome | `chrome: <major>` | `CHROME_FLOOR_VERSION` and the two hashes; below 115 also per-platform `CHROME_FLOOR_POSITION_<PLATFORM>` values, commit positions of the Chromium snapshots; `<PLATFORM>` is `LINUX_X64`, `MACOS_ARM64`, `MACOS_X64` or `WINDOWS_X64` | the floor build as the machine's Chrome |
| Firefox | `firefox: <major>` | `FIREFOX_FLOOR_VERSION` and its hash | the floor build as the machine's Firefox |
| Safari | `ios-simulator-runtime: <version>` | nothing: the runtimes are this repository's table | the simulator of that iOS version, whose Safari is that version |
| The SDK | `fvm-floor: true` | `FLUTTER_FLOOR_VERSION` | `FVM_FLOOR_DART` and `FVM_FLOOR_FLUTTER`, the floor SDK's programs, beside the pinned SDK |

A Chrome older than 112 has only the old headless mode, which exits when its page has loaded; the capability starts such a build through a launcher that opens a debugging port, so a test program that starts it keeps it. The support tool computes a browser's floor from the package's calls and from what the compiled program needs, and writes the major into the row.

Five more folders have a place of their own:

| Folder | What it is |
|---|---|
| `tool/support_matrix/` | the support tool, a Dart package that computes a package's support model; a package runs it through `tool/ci_tool.sh` |
| `tool/doc_samples/` | the doc-samples tool, a Dart program that holds every Dart sample of a package's documents equal to a region of a file the package proves; a package runs it through `tool/ci_tool.sh`, see [its README](../tool/doc_samples/README.md) |
| `tool/deploy/` | the deploy engine of a repository's app to its own server, and the DNS adapters it calls; a repository runs it through `tool/ci_tool.sh`, see [`DEPLOY.md`](DEPLOY.md) |
| `tool/debug-ssh/connect.sh` | logs in to a runner that `actions/debug-ssh` opened; a person runs it from the checkout |
| `mac-runner/` | the controller of an organization's own Mac runner, a Python program with its own README; `actions/plan` and `mac-runner-selftest.yml` use it |

## Two consumption mechanisms

**Reusable workflows** (`workflow_call`). A repository's workflow file is a thin caller. It owns the `on:` triggers, the `concurrency` group and any privileged-trigger `zizmor: ignore` comment, and it calls a workflow here with `uses: whuppi/ci/.github/workflows/<name>.yml@vX.Y.Z`. The callee owns the jobs. A caller job must grant the union of the callee jobs' permissions. Callees take a `runner` string input and no `workflow_dispatch` choice menu: the menu belongs on the caller's side.

**Composite actions.** A repository's own workflows (its fast-gate `ci.yml`, its cross-target `full-test.yml`) call `whuppi/ci/actions/row@vX.Y.Z`, which sets up capabilities and runs a Makefile target. The Makefile is the single source of truth for what CI runs, so the same command runs locally and in CI.

## row, the orchestration contract

`row` is two actions and nothing else: `row-setup` (every capability that sets up), then `row-run` (the make target on its direct, emulator or `linux-vm` path, and the cache saves). A package whose toolchain this repository does not know calls `row-setup`, its own steps, then `row-run`, and needs no copy of anything; its rows set `fvm: false`, so none installs a Flutter SDK. When `row-setup` fails, `row-run` is skipped whole, its cache save included.

### The row

A workflow hands over a row whole: `row: ${{ toJSON(matrix) }}` in a job you write, and `row: ${{ env.CI_ROW }}` in the steps file of the generated rows jobs, each of which sets `CI_ROW` from its row. Those steps never read `matrix`. The first step of `row-setup` and of `row-run` is `tool/ci/resolve_row.sh`, which gives every later step its value: the key of `row-overrides` when it names it, else the row's, else the key's default. `row-overrides` is for what only the run knows, such as the event or the schedule. It may name only the keys that `tool/row_keys.txt` marks with `+` (`cache`), which change how a run caches and never what it proves, since an override of what a row proves would make its name and the support table untrue; `resolve_row.sh` refuses any other key, one of `row-extra-keys` too. `tool/row_keys.txt` lists the keys. A key of the row that it does not list fails the step, unless the caller names it in `row-extra-keys`. A list a row carries is words separated by spaces, since a row value holds no newline; a list of lines keeps working, and either way the list splits at any whitespace, so an entry can hold no space. A test holds that list equal to the `steps.row.outputs` that `row-setup` and `row-run` read. A new capability is therefore one key in that file and no edit in any repository's workflow.

### Caches

No repository uses the GitHub Actions cache. The one store is `capabilities/registry-cache`: the package `ghcr.io/<owner>/<repo>/cache` of each repository, public, never shared between repositories. The row key `cache` says what every cache of a row does: `off`, `read`, `save`, `write` (restore nothing, then save: a build from nothing that replaces the archives), or `auto`, the default, which saves on a protected branch and reads anywhere else.

- **A slot and a key.** A slot is the thing there is one live archive of (`gradle-linux-x64`), and it is the package's tag. The key says what the archive was made from; it is an annotation, compared whole. The same key is an exact hit. An archive with another key is used only where the tool that reads it checks its own work.
- **What is kept.** Gradle's downloads and the outside Rust crates as cargo downloads them (an older archive is used too) and the snapshot of an Android emulator (exact only). The Flutter SDK, the pub packages, CocoaPods and the Android SDK are fetched fresh.
- **Our own compiled code is never cached.** No Rust target folder and no built artifact is saved or restored: every row builds the vendored crates from its checkout, so no row can test a build of other sources.
- **Who writes.** A registry has no scope per branch, so what one run writes every run reads. The capability saves only when `github.ref_protected` is true. A restore needs no credential.
- **A cache never fails a row.** A restore that fails for any reason is a miss with a warning, and a failed save is a warning. An archive with a member outside the paths of its cache is refused before it is unpacked.
- **Life.** An archive in use is saved again after 7 days. `registry-cache-prune.yml` deletes a version with no tag after 2 days and every version after 30.
- **What holds the rule.** `tool/outside_actions.txt` has one line for each outside action and says how it caches; the workflow lint refuses an action with no line. `actions/gate` lists the Actions caches of the run's own ref and fails when there is one.

What `row-setup` learns and the make target needs travels in one file, `$RUNNER_TEMP/run-env.sh`. Each capability appends its own results to it as it runs — `write_result` of `tool/ci/capability_lib.sh` writes one `export <FOLDER>_<KEY>` line per result, the capability's folder and the result's key in upper case, an underscore for a hyphen or a dot (`IOS_SIMULATOR_UDID`, `RUST_CACHE_HIT`, `FAT_VOLUME_PATH`, `FVM_FLOOR_DART`) — and `row-setup`'s last step adds the one thing that is not a capability's result: the path of the file the Rust capability wrote its cargo settings to. That step outputs the path as `env-file`, and `row-run` sources it before it calls make, on the direct, emulator and `linux-vm` paths alike (the file is copied into the guest and sourced there at the same path). A result of several lines reaches the step output alone, and one name belongs to one capability, so a key written twice holds the later answer. A value every later step of the row needs, such as the chosen Xcode's `DEVELOPER_DIR` or `MOZ_ASSUME_USER_NS` for Firefox before 124, is written to `GITHUB_ENV`; the capability results only the make target needs stay in the run's env file.

`row` is a flat list of `if:`-gated capability calls with no logic of its own. The run command is authored once into `/tmp/make-run.sh` (`flutter doctor -v`, then `make <target>`), and the direct path and the emulator path both execute that file, so the two cannot drift. Doctor runs against the fully set-up environment (a live emulator on Android, the host elsewhere), on the line before make.

The Flutter SDK is the one capability a row has unless it says otherwise: the row key `fvm` defaults to `true`. A row with `fvm: false` installs no SDK, its run script sets no `DART` and runs no `flutter doctor`, so a Rust-only or shell-only row pays for neither. Such a row cannot run inside `linux-vm` yet, since the machine is given the SDK cache of the host.

A run decides what it takes once, before any machine, with the `plan` action. It answers the row classes the run takes, then the ids of the plan table's jobs those classes name (`tool/support.plan.json`, which the support tool generates), and each generated rows job's `if` asks only whether its own id is in that answer. A row outside the run never gets a machine, so every job that starts has work. A pull request from a fork drops the jobs whose grant writes, except those of a check that states `on_forks: true`: they run with the read-only token GitHub gives a fork, and save nothing. The files no row reads are the model's `unread` list: every row's copy of the repository deletes them right after checkout (`actions/row-setup/drop_unread.sh`), so a row that reads one fails on its next run and a wrong list cannot go unnoticed. A pull request whose every changed file is unread takes exactly the rows that keep those files (`unread: keep`), of the classes its base asks for: no other row can see the change. The support tool puts them in jobs of their own (`rows-<class>-unread-keep`), since a plan lists whole jobs, and such a job never waits for one that this run leaves out. On doubt the run is not reduced: when GitHub cannot list or count the files, or lists fewer than the pull request has (it lists at most 3000), every row of the classes runs, and a notice says why. A pull request whose merge starts a release takes every class and is never reduced, into `dev` as into `prod`: a release is not cut from a run that left something out. The plan asks `release.sh --gate` with the range the merge will be, as the release workflow asks it of the push, so the two cannot disagree; when it cannot ask, the run takes every class. One notice then says the version and the jobs for each class and runner label. A repository may keep the reduction for a release of unread files alone with `unread-at-release: reduce` and its reason, as whuppi/ci does. A test label means every row it names. A check of an unread file that needs no SDK is a static check, which is no row and always runs.

Every job that takes a machine is one of four kinds, and `tool/lint_workflows.sh` refuses any other job of a workflow with a gate job, and a job named `capability:` in any workflow:

| Kind | Runs | Machine | Written by |
|---|---|---|---|
| `plan:` | always, first, deciding the run | the gate's runner, a literal | by hand |
| `static:` | always, no matrix, no capability, no row | the gate's runner, a literal | by hand |
| a row (`rows-<class>`, `rows-<class>-unread-keep`, between the `# support:begin rows` and `# support:end rows` markers) | when the plan names it | the row's own runner | the support tool, from `tool/support.yaml` |
| `gate:` | always, after every other job of its workflow | the gate's runner | by hand; its `needs`, every other job of the workflow, is written by the support tool |

`gate: <name>` needs every other job of its workflow and runs `actions/gate`, which judges each needed job against the plan. A job the plan lists must succeed, and may be skipped only when a job it waits for did not succeed. A job the plan does not list must be skipped, and a static job must succeed. A plan that did not succeed fails the gate. An ahead job that fails only warns. `tool/lint_workflows.sh` holds the gate's shape: a workflow with a gate job or with rows jobs has exactly one gate, and a workflow that calls `plan` has one weekly and one monthly schedule. A workflow with no plan gives `actions/gate` no `jobs`, and then every needed job must succeed. A drawn row (a row whose `hardware` asks something the runner may or may not be) is a chain of jobs, and the gate judges it as one: exactly one draw ran the row and succeeded, every draw before it succeeded and gave its runner back, every draw after it was skipped. A draw's result is read before its output, since a cancelled draw hands out outputs too, and a draw that succeeded without saying `true` or `false` of itself fails the gate: silence is no proof that the row ran. `retry.yml` runs a draw that found nothing fit again on a later attempt.

A machine of ci's can stand in for a macOS runner label: `tool/support_matrix/data/places.json` lists the labels and the machines, and the support tool writes each row with both answers (`tool/support_matrix/README.md` has the words). Whether a run uses the machines is one switch, the model's `virtual_macs` (the support tool writes it into the plan table, so a pull request from a fork has it too; absent is off). Only the manual run of this repository's own checks names another answer, with the input `virtual-macs`. A run without the image key for a machine that needs it takes the hosted runner. The label `hosted-runners` keeps an own machine away and moves no row out of a virtual Mac. Each row is one job wherever it runs. Before a row's capabilities run, `actions/hardware`, which `row-setup` calls, says what the runner is and compares the macOS, the Xcode and the processor it finds with the label's line of the table and fails on a difference. An arm64 macOS machine has no screen until a row's keys ask for one: `chrome` gets a graphics device that the runner draws on its processors, and `safari` or `ios-simulator` get that device and a logged-in session that every command of the row runs in (`actions/capabilities/macos-vm/screen_level.sh`); a row whose target opens an app's window and has none of these keys names its screen with `screen: login`. A row picks the machine's macOS with `macos-vm-system`, 27 (the default), 26 or 15 (`actions/capabilities/macos-vm/systems.txt`); the boot fails a guest of another major version and prints the macOS and the Xcode, which the row's end repeats.

### What a gate's name says

A green gate says that every job its pull request must pass was judged. Two facts of GitHub decide how that is kept:

- GitHub's required checks read the newest run of a workflow on a commit ("required status checks only evaluate the latest check suite for each workflow", in GitHub's "Troubleshooting required status checks"). So every run of a workflow with a required gate answers for the whole pull request, and a run that judges less than another must not exist in that workflow.
- A skipped job counts as passed, and a commit can be the head of pull requests into two branches, or of one whose base branch was changed.

So a repository has two workflows with a gate, and a third when its rows need the image key, and each gate's name says what it judged:

| Workflow | Started by | Judges | Gate on a pull request into `dev` |
|---|---|---|---|
| the checks workflow | a push to the pull request, a reopen, "Ready for review", a conversion to a draft; a schedule; a person | the tree: the static jobs and every row of the classes the plan takes | `gate: Checks into dev` |
| the strangers' workflow, on `pull_request_target` ([below](#a-strangers-rows-that-need-the-key)) | a push to the pull request, a reopen, "Ready for review", a conversion to a draft | the rows that need the image key, of a pull request from a fork; none for any other | `gate: A stranger's key rows into dev` |
| the pull request workflow, which calls `pull-request.yml` | a push to the pull request, a reopen, "Ready for review", a conversion to a draft, an edit of the title, the body or the base branch | the pull request: its title, the authors of its commits, its two branches, the rules of its base | `gate: Pull request into dev` |

- **An edit starts the pull request workflow alone.** It changes nothing a row reads, so it starts no run of the checks workflow, and no run of the checks workflow takes fewer classes than the pull request's base and labels ask for.
- **The name ends with the base branch**, written as one fixed expression (`tool/ci/gate_name_lib.sh`), and the ruleset of a branch requires the names that end with that branch. A gate judged with the classes of `dev` cannot satisfy `prod`.
- **After a change of the base branch** the pull request has no checks gate for the new branch, and waits. Push a commit, or close and reopen the pull request, to start the run that judges it.
- On a schedule or a run by hand there is no base branch, and the gate has its plain name, which no ruleset requires.

**A draft pull request runs no row.** Machines open pull requests, and each one used to start every row at once. A draft takes no class, whatever its base or labels, and its static jobs still run. Its gates are named `gate: <workflow name>, a draft: no row ran`, so the name a ruleset requires is never reported on a draft: the required check stays "waiting", which is neither a green that hides rows nor a red that looks like a fault, and GitHub merges no draft anyway. "Ready for review" is an event, and its run takes the classes of the pull request. Each gate's workflow also runs on a conversion back to a draft: `cancel-in-progress` then ends the rows that run, and the ended run's gate, named for the base branch, is red on that commit until the pull request is ready again and its run judges it. A run of a draft that is started again reads the draft's event again, so it takes no row and reports no required name; in the same concurrency group it ends a run in progress, whose gate then fails and does not pass. A workflow of a package's own that runs rows on `pull_request` (`only_in`, `also_in`) takes no class from the plan, so the workflow lint holds its job to `if: github.event.pull_request.draft != true` and its types to those five.
- **No label starts a run.** The plan reads the pull request's labels when it runs (`actions/plan/pull_labels.sh`), so a test label counts from the next run on, and a notice names the ones it read. For the commit that stands, a person re-runs all jobs once the run has ended: a re-run keeps its event and reads the labels anew. When the labels cannot be read, the run takes every class, on hosted runners, since a label may have asked for either.
- **A re-run by hand counts as an attempt of the automatic retry** (`tool/ci/retry_run.sh`), which counts the attempts of a run whoever started them. So a job that fails after it is not run again by itself, and a job that never got a machine has fewer tries left. A person who re-ran the run is watching it, so nothing resets the count.

`tool/lint_workflows.sh` refuses a gate on `pull_request` or `pull_request_target` whose name does not end with the expression, a workflow with a gate that runs on `edited`, `labeled` or `unlabeled` and is not the caller of `pull-request.yml`, that caller without `edited`, without a gate or with rows, and a repository with a gate on `pull_request` and no such caller. `tool/ci/required_checks.sh` computes the names of a branch from the tree, those of `pull_request_target` among them, and refuses a gate name with any other expression.

### How a capability is written

Capabilities are independent actions under `actions/capabilities/`, each setting up one thing (a JDK, a pinned Chrome, an emulator). A capability's logic is a script beside its `action.yml` (`install_firefox.sh`, `boot_vm.sh`, `make_volume.sh`), with a test that runs offline on stubs and fakes. The YAML passes inputs and writes the fixed lines; a script writes `GITHUB_ENV` only for a fixed literal line or a value every later step of the row needs (the selected `DEVELOPER_DIR`).

- A script that does one thing is named `<verb>_<object>.sh`; a script with phases is `<object>.sh <phase>`; no two scripts share a name.
- A script finds the repository root, runs a write as root and hands results back through `tool/ci/capability_lib.sh` (`ci_root`, `as_root`, `run_env_file`, `write_result`). A result is a `key=value` line appended to the file `RESULT_FILE` names, which the YAML sets to `GITHUB_OUTPUT`, and, for a script under `actions/capabilities/`, an `export <FOLDER>_<KEY>` line in the run's env file, which is the same result read as the make target's environment.
- A script reaches a step as `INPUTS_<NAME>` for an input and `ROW_<NAME>` for a row value. A fault is `::error::<capability>: <message>` on stderr.
- Every wait a script makes has a limit, declared once in a block at the script's top (see Time limits).
- **ci runs only on machines that are thrown away after the job**, and installs and deletes on them without asking again. `require_throwaway` (`tool/ci/capability_lib.sh`) refuses every other machine once, at the front: the first step of `actions/hardware`, which every row passes, and of `actions/debug-ssh`. It passes a GitHub-hosted runner and a runner started with `CI_THROWAWAY=true`. A virtual machine that ci starts is asked on its host alone. `actions/capabilities/macos-vm/clear_disk.sh` asks the same function once more, since it removes toolchains and a person may run it by hand.

### A machine holds nothing of its runner

A row in a virtual machine runs the package's code, so nothing of the machine's is trusted on the runner.

- **The results are read through first.** `tool/ci/take_results.sh` takes the guest's `test-results/` into a new folder of the runner's temporary space, refuses the whole archive for a link, a path that leaves, a special file or more than 512 MiB, and places only then, never through a link of the workspace.
- **No word of the guest is a command, at any call.** A guest's shell start file can print before any command once the package's code has run. Every ssh into a machine goes through `guarded` (`tool/ci/guard_lib.sh`) or `tool/ci/guest_output.sh`, which put what reaches the step's log between `::stop-commands::<a random word>` and its end; what a caller captures is the caller's. The phone's log and state, which its app writes, are printed the same way. `tool/ci/lint_actions.sh` refuses an unguarded ssh.
- **qemu runs as a user that holds nothing.** `tool/ci/close_host.sh` makes it: no sudo, no right to read another user's process. It reads the image and writes its own disks, logs and one folder, each granted by name (`tool/ci/grant_access.sh`), so a guest that breaks out of qemu finds no file that the runner runs. The runner's own process keeps the job's secrets in memory until the job ends; this is why that user must not be the runner's.
- **The way to the host is closed.** New connections of that user to any address of the runner, to `169.254.0.0/16` and to Azure's platform address `168.63.129.16` are refused, but for name resolution and the ports of a phone beside the machine. Each refusal is logged, and `tool/ci/refused_ports.sh` prints what was tried when the machine is stopped.
- **A phone beside a machine is held like the machine.** Its shell reaches the runner's loopback at `10.0.2.2`, and the package's code drives that shell. So its emulator and an adb server of its own run as the machine's user (`android-emulator/phone_user.sh`), which may open the phone's adbd (5555), that server (5038) and the page of the browser's proof (5039). The phone and the machine can end that server, so the runner's own adb clients name it in a way that never starts one (`ADB_SERVER_SOCKET=tcp:127.0.0.1:5038`). The server is the phone's, not the runner's: what it answers is read as the guest's word. The row `check-phone-walls` of this repository tries it from the phone's shell on every push.
- **The image key reaches setup alone.** `actions/row` takes it as `image-key` and hands it to `row-setup`; `row-run`, which runs the package's code, has no copy.

### A stranger's rows that need the key

A stranger here is a pull request from a fork, one of a member of the organization who works from a fork among them. A fork gets no secret, so its own run cannot open an encrypted macOS image: its plan leaves those rows out and says so.

The road exists to replace a dangerous habit. Without a safe way to run them, a maintainer tries a stranger's Intel change by pushing the stranger's branch into the repository, and then the stranger's workflow file and tree run on the runner beside every secret.

The rows run in a third workflow the support tool writes (`strangers.yml`), on `pull_request_target`: the workflow, the row list and the one step are the base branch's, and the plan takes those rows for a pull request from a fork alone. It never moves one to a hosted Mac, and a run of it without the key is red. A pull request of this repository whose own run holds no key is red too, since a green gate would stand for rows that no run ran. On such a pull request the gate of this workflow is green and ran nothing: a required check has one fixed name, so its name cannot say so, and the plan's notice does.

Its safety rests on the job holding nothing else, not on the machine's wall alone:

- **The runner never holds the tree.** No checkout. The machine fetches the head commit from this repository (`refs/pull/<n>/head` of a fork's pull request is there) by its forty hex digits, with its submodules, and deletes the unread files there (`macos-vm/guest_fetch.sh`). A row that names a source must run in a macOS virtual machine (`tool/ci/check_source.sh`).
- **One secret, a token that reads.** The image key is in the environment of the setup steps of the approved rows jobs alone; the plan and the gate, which nobody approves, hold no secret.
- **A person approves it.** The rows' jobs name the environment `strangers`, which has a reviewer and no secret (`.github/reviews.yml`). The plan job is red when GitHub holds no reviewer for it. GitHub's approval of outside contributors does not hold this trigger, so without it anyone could start a machine for hours.
- **The lint holds each of these** (`tool/lint_workflows.sh`, the strangers' road), and `.github/zizmor.yml` allows the trigger for this one file.

Both gates are required for every pull request; on the one pull request that adds the workflow, `Required checks` asks for no rule yet (`tool/ci/check_required_checks.sh`), and the ruleset is applied right after its merge.

What it costs: the rows, the steps, and every script of ci that runs on the runner or sets the guest up are the base branch's, so a stranger's change to one of them is tried only after the merge. In whuppi/ci those scripts are the product.

### The paths a run takes

A row with `linux-vm` runs on a third path beside the direct one and the emulator one. `row-setup` refuses the keys that cannot work in the machine (`linux-vm/check_row_for_vm.sh`) and boots it after `fvm`. `row-run` hands the same run script to `linux-vm/run_row_in_vm.sh`, which copies the SDK and the package into the guest at the paths they have on the runner and runs the script there. The machine is stopped when the run ends, also after a failure.

**The Android emulator** carries a teardown watchdog. On CPU-starved CI emulators Flutter's teardown hangs (adb force-stop on Binder IPC, a fire-and-forget DDS shutdown). Flutter ends such calls itself from 3.47 on; for an older one the watchdog does, and only when no test can still run: DDS once the report of its run holds the `done` event, an adb call once it has been there at two looks, 30 seconds apart. The verdict needs both the command's exit code 0 and a green report. `tool/ci/reconcile_test_json.sh` judges each report by itself: every test that started ended with success, each suite ran as many tests as it counts, and each suite is there. The console is not read, since a test whose connection was lost gets a tick there without having run. The report paths are an input (`report-json`, default `test-results/int-android.json`) that the repository's make target must write to; a target that runs `flutter test` more than once names each report, separated by spaces, and one that is missing or red fails the row.

**An iOS simulator row** carries a launch watchdog (`ios-simulator/launch_watchdog.sh`, named by the capability's output and applied by `actions/row` as a prefix to the run). Flutter's tool learns the VM service's address from one line of the simulator's live log and waits for it with no limit. When the app prints that line before the log stream has attached, the tool stays at "Waiting for VM Service port to be available..." until the job's limit. When that line stays the last output for `IOS_SIMULATOR_LAUNCH_LIMIT` seconds (default 120), the watchdog ends the run and the app in the simulator, says so in the log, and starts the target again, up to `IOS_LAUNCH_RESTARTS` times (default 2). It reads a trace line, so the target must run Flutter with `-v` on CI. A run that ends by itself, with any exit code, is never started again, so a real failure is never retried. The race is [flutter/flutter#181771](https://github.com/flutter/flutter/issues/181771), fixed in the tool from Flutter 3.51 on; the watchdog goes when no repository pins an older Flutter.

**An iOS simulator that never boots.** `simctl bootstatus` waits for as long as the device takes, and a device that stops halfway keeps it for ever. `ios-simulator/boot_lib.sh` ends it at `IOS_SIMULATOR_BOOT_LIMIT` seconds, on both paths of the capability and in the walk of the runtime table. The row then fails with what the device waited on, the booted devices and the load of the Mac. A boot that the simulator itself calls failed (`Data Migration Failed`) is another case: the device is deleted, a new one of the same type, runtime and name is booted once more, and a warning says why. A boot that says nothing new for `IOS_SIMULATOR_STILL_LIMIT` seconds hangs and is treated the same way; a slow one goes on saying what it does. It happens before the row's command alone, and never after the limit of the whole boot, which would then be taken twice.

**A phone's first page.** A phone that says it has booted may refuse to open an address, or open its browser and load nothing, and a test program that meets it gives up after three minutes with no test run. So a phone row proves one page before its command starts: `prove_page` of `tool/ci/page_lib.sh` serves a page from the machine, opens it through `tool/phone_browser.sh` as a test program does, and waits until the page has run a script that asks the machine for a second address, and until its animation frames keep coming (five seconds in a row with a frame in each and 30 together, within a minute of the load). A page that something covers can load, run its timers and be told that it is visible, and get no frames, so a suite that waits for one hangs; such a page fails the row by name. The exit code of the open command proves nothing: both `simctl openurl` and `am start` answer that all is well for a page that never loads. A page that was opened and does not load is closed and opened again, with a warning. `phone_browser.sh` opens Firefox for Android with Mozilla's switch for a measured run, which skips the welcome screen that covers every page, and gives Chrome its notification permission from Android 13 on, so that it does not ask for it over the page. Every iOS simulator row does this in Safari (`ios-simulator/prove_safari_page.sh`, in the setup). An Android row on Linux or macOS does it in the browser it asks for (`android-emulator/browser_page.sh`, after the emulator has settled): Firefox when the row installs it, else Chrome when the row names a `google_apis` image that holds it; a row with neither opens nothing. When the limit passes, the row fails, says how far the page came, prints what the phone and the machine say, and saves a screenshot in `test-results/`. The Android report is also made when the row's command fails.

**A phone's screen while the command runs.** A test program closes the browser before the row's command ends, so a screenshot taken after a failed command shows the home screen. An Android row with a browser therefore saves the screen every 20 seconds beside the command (`browser_page.sh watch`), and keeps the newest four, named by the UTC time a run's log uses. A command that succeeds leaves none. When a row fails, in its setup or in its command, `actions/row` uploads the pictures of both phones, and what an iPhone left of its pages, from `test-results/` as the artifact `phone-screens-<the row's name>` (`actions/row/artifact_name.sh`), kept for seven days, and the report says so. The artifact of a failed Android row, with or without a browser, also holds the adb server's log, and the row's report counts the connections to the phone that ended after it had settled (`adb_log.sh` of the `android-emulator` capability). The upload uses the runner's own token, so a job needs no permission for it. A package that calls `row-setup` and `row-run` without `row` uploads the folder in a step of its own. A row in `linux-vm` has no phone, so it has no pictures. An iPhone row's screen is saved once for each browser the row closes, not while its command runs.

**How an iPhone's page was lost.** A test program whose page is lost says "Connection closed before test suite loaded", and one whose page never came says that it timed out; neither says why, and both faults are too rare to wait for with a probe. So each row with a simulator leaves what tells the cases apart. `phone_browser.sh` writes one numbered file for each browser it closes, just before the close: when the browser was opened, the phone's web processes, the load, and one screen. That is all a row that passes pays, and `actions/row` prints its seconds. A failed open command is one line of `ios-simulator-open.log`. When the row has failed, `ios-simulator/lost_page.sh` reads Safari's own log for the time of each browser and names the first thing that happened to the row's page: its process ended (with the reason), the network process ended, the page was reloaded or left, Safari is gone, it never opened, it opened and never loaded, or "not decided". It prints the phone's and the Mac's lines on a process that ended and each new crash report, and `actions/row` uploads the files with the pictures. When a row reaches its limit, `row_limit.sh` calls it after the target has ended and before the hung target and the shutdown of the simulators, since nothing can be read from a phone that is off; its time comes out of the minutes the job has past its row. The close code of the page's WebSocket would add nothing: each case shows without it.

### Time limits

A hang is caught by the code that knows what it waits for, and it names the thing it waited for. Every level outside that is a backstop that is always there. When a backstop fires, an inner limit is missing, and that is a defect.

| Level | What it bounds | Where the number lives | Unit |
|---|---|---|---|
| test | one Dart test | the package's `dart_test.yaml` and `t(N)` | seconds at a desk, × the row's `slowdown` (passed as `SLOWDOWN`) |
| wait | one command or poll in a script | the script's limit block | seconds |
| value | one value of a walk | the walking script's limit block | seconds |
| row | the row's make target | the check's `timeout_minutes` in `tool/support.yaml` | minutes |
| job | the whole job | the row's `job_timeout_minutes` (`timeout_minutes` plus `reportMinutes`), as `timeout-minutes` | minutes |

- **The limit block.** A script declares each limit once, right after its header: `: "${ANDROID_EMULATOR_BOOT_LIMIT:=600}"   # the emulator reports boot_completed`. A name ends in `_LIMIT` (a wait's length) or `_PAUSE` (the gap between two looks). Under `actions/` the name starts with the folder's name. A name two scripts of one folder read lives in `<folder>_limits.sh` beside them (`android_emulator_limits.sh`). A test sets the same variable to a fraction of a second, so production and test run one path. `bounded` ends a command, and `wait_until` repeats a look until it succeeds, until a probe says stop, or until the limit, in `tool/ci/wait_lib.sh`.
- **The row and the job.** `timeout_minutes` is required on every check that is not local. `actions/row-run` runs the make target under `bounded` for the timeout less what setup used and a reserve, on the runner, in the emulator and in `linux-vm`. A hung target is a failed step that names it (`row make <target>: … did not end in N seconds`). GitHub's `timeout-minutes` is the backstop for checkout, setup and post steps: a generated row carries it as `job_timeout_minutes`, `reportMinutes` more than `timeout_minutes`, so that the steps after a hung target can report it. A job that reaches it reports `cancelled` with the annotation "has exceeded the maximum execution time", and `tool/ci/job_timeout_lib.sh` turns that into a failure for the retry and both ledgers.
- **A walk.** A walking check names its two per-value limits (`walk_limits`), and the support tool computes the row's timeout from them and the number of values. A timeout above the runner's ceiling (360 minutes hosted) is a `timeout-over-ceiling` problem: split the walk.
- **A check that runs tests.** It states `inner_limit_seconds`, the longest single wait its own guards allow at a desk. Its row's limit is the healthy timeout plus one full expiry of that bound times the row's `slowdown`, so a test that hangs inside the healthy window is ended by its own bound first. Its `hung` target is run once after the row's target is ended at its limit, to name what never finished.
- **The numbers are set by hand**, each from a measurement. `tool/ci/timeout_report.sh`, run weekly by `absorbed-failures.yml`, prints each job's limit beside its slowest successful run and judges nothing.
- **The walls:** the support tool refuses a check without `timeout_minutes`; `tool/lint_workflows.sh` refuses a job with steps and no `timeout-minutes`; `tool/ci/lint_actions.sh` refuses a limit outside its block, a name declared twice or never read, a limit no test lets expire, any other way to end a command, and a call to a phone (`adb`, `simctl`) that runs under no limit or is captured from `bounded`; `tool/lint_shell.sh` refuses a `curl` without `--max-time`.

### A check never passes by skipping

A check that cannot find what it needs to run (a base tag, a tool, a file, a folder) fails and names what is missing. It never passes by skipping: a green run means that something was judged. The model refuses a rule that judges nothing, `actions/gate` lets a planned job be skipped only when a job it waits for did not succeed, and in a script `tool/lint_shell.sh` makes every explicit early success a line that carries its reviewed reason, `# passes: <reason>`: an `exit` or `return` whose status is 0, a variable or nothing at all after a command that succeeded, and a `|| continue`, `|| true`, `|| :`, `|| break` or `&& continue` on a line that looks for a file, a folder, a tool or a git tag. It reads scripts and the `run:` blocks of workflows and actions; a final statement is exempt only in a script under `set -e`. It does not see a fall-through: an `if` with no failing `else` that does its work only when a tool is there passes the lint, so a green lint does not say that no check skips. No lint can know what a script needs, so the reason is for a reader to judge; write one only when the early success is true, and otherwise make the check fail. The lint itself fails when `shellcheck` or `yq` is missing, and this repository's `make check` fails when a Dart SDK, actionlint or pipx is.

### The symbol ceiling of a Linux library

A library built on a newer system than its users' loads nowhere older, and the build says nothing. `tool/check_glibc_ceiling.sh --glibc <x.y> <library>...`, run by a package through `tool/ci_tool.sh`, reads the versions each library asks of the system, in the manner of Python's auditwheel, and fails on a newer `GLIBC_`, `GCC_`, `GLIBCXX_` or `CXXABI_` version than the floor allows, or on a name with no number (`GLIBC_ABI_DT_RELR`, `GLIBC_PRIVATE`) the floor's systems do not have. The floor is the package's own pin and the argument is its only input. What `libgcc_s` and `libstdc++` hold at a glibc is a fact of the world, so it is this repository's table, `tool/glibc_floors.tsv`, one line a floor and a machine, read from two systems at that glibc; a floor with no line is refused. It reads with `readelf`, `llvm-readelf` or `objdump`, so it checks a Linux library on any developer's machine. It proves that a library can load at the floor, not that it behaves there: a row that runs it does.

### Script access: two paths, never crossed

A composite action reads its own repository's files through `GITHUB_ACTION_PATH`. The runner materializes the whole action repository under `_actions/…`, separate from any repository checkout. The depth from an action file to the repository root:

| Action file | Repo root |
|---|---|
| `actions/capabilities/<x>/action.yml` | `$GITHUB_ACTION_PATH/../../..` |
| `actions/debug-ssh/action.yml`, `actions/release-tool/action.yml` | `$GITHUB_ACTION_PATH/../..` |

Each such `run:` block sets a `CI_ROOT` from that depth, sources `"$CI_ROOT/tool/versions.env"` and calls the tool scripts through it. `row-setup` and `row-run` sit one level higher, so their root is `$GITHUB_ACTION_PATH/../..`: both read `tool/row_keys.txt` through `tool/ci/resolve_row.sh`. The YAML of `actions/row` reads no repository file.

To run the shared `release.sh`, prefer the `release-tool` action over a workspace checkout, in every workflow, reusable or repository-authored. It runs the script from the action cache in the repository's working directory, so (a) its ref is Dependabot-bumpable like any action (a checkout step's `with: ref:` is not), and (b) nothing shared sits in the workspace to leak into a stamped release tree or a pub tarball. The remaining `.ci-tool/` checkout pattern is for reusable-workflow jobs that need several tool files at once (the workflow lint of `pr-checks.yml` needs `versions.env`, `lint_shell` and the commit-types fallback). As defense in depth, release.sh's discover excludes `.ci-tool` from the stamped tree even though nothing should put it there.

### The archive a package uploads

`tool/check_archive.sh` lets pub write the archive in place of the upload and reads the list of its files from it. A package runs it as `make archive`: in a row that keeps the unread files (`keys: { unread: keep }`), since those files are in the archive, and in the release. The shared `release.yml` builds and checks the archive once, from the stamped tree and before the tag, and uploads that file with `--from-archive`: a refused archive costs no version, and the bytes that were checked are the bytes that are uploaded. Its jobs take the commit the gate judged and not the branch, which may move between two jobs.

A package whose archive holds what its own release uploads, such as the hashes of its binaries, cannot make that archive before the tag. It writes its own release workflow, with the same target and the same upload, in the order it needs; no lint and no support rule asks where the check stands. Its row on every pull request is what protects the version.

`--to-archive` and `--from-archive` are options that pub does not list in its help. When an SDK drops them, `check_archive.sh` says so by name.

## The versioned release and the ref stamp

whuppi/ci ships immutable version tags cut from `CHANGELOG.md`. Repositories pin exact versions and upgrade one repository at a time through a grouped Dependabot pull request that runs that repository's own CI. That is the whole reason for versioned releases: a shared-CI change lands in each repository on its own schedule, tested by the pull request that adopts it, never all at once. The same holds for everything a run reads: what a package runs comes from its own tree and from the release it pins, and nothing of ci's `main` or of any branch is read when it runs.

The subtlety is internal self-consistency. whuppi/ci's own cross-references (row to its capabilities, a reusable workflow to its `.ci-tool` checkout) must resolve to the same version the repository pinned. On `main` every internal ref says `@main` (and `ref: main`), so the repository is self-consistent for anyone who consumes `@main` and for its own pull request checks. At release time `self-release.yml` (or `make release` locally) runs the shared `tool/ci/release.sh --discover`. Its `release_stamp_tree` hook (in `tool/ci/release_hooks.sh`) rewrites, in a detached commit, every `@main` to `@vX.Y.Z` and every `whuppi/ci` checkout's `ref: main` to `ref: vX.Y.Z`. The commit is tagged and the release is created. The recipe to cut one is in [`UPDATING.md`](UPDATING.md).

`main` never carries the ref stamp. The `internal-refs-are-main` job of `checks.yml` fails any pull request that hand-writes a version tag into an internal ref, so a stamped ref cannot leak back onto `main` and freeze the internals at an old release. The refs name `whuppi/ci` literally, so a fork's release stamps `@vX.Y.Z` onto refs that still point at the whuppi repository.

Because these first-party refs are `@main` or `@vX.Y.Z` and not SHA-pinned, zizmor's blanket `unpinned-uses` policy would reject them. `.github/zizmor.yml` sets a `ref-pin` policy for `whuppi/ci/*` only: the tag or branch ref is the pin, and the ref stamp makes it exact at release. Every third-party action still requires a SHA. Repositories carry the same one-line config so their own `@vX.Y.Z` pins pass the same gate.

## The release surface

One engine, `tool/ci/release.sh`, releases every repository: repositories run it through the release-tool action, and this repository runs it directly. It is changelog-driven: a two-lane model (`CHANGELOG.md` and `CHANGELOG.pre.md`) for packages, a single lane (`CHANGELOG.md` on `main`) for this repository. It gates on "one new version at the top; every heading below is tagged", discovers the version, stamps a tag commit and creates the release.

A release starts when a push adds a version heading. A heading that carries the line `<!-- release: hold -->` starts none, and takes bullets over as many pull requests as the work needs, until a push removes the line. Per-repository tree edits at stamp time are the `release_stamp_tree` hook in each repository's `tool/ci/release_hooks.sh` (this repository: the internal-ref freeze; pdf_manipulator: extra asset hashes). The mode tables live in each script's header; read those, not a copy here.

## What stays repository-side

whuppi/ci owns the jobs and the shared supply chain. The repository owns what to run them on and what to run:

- triggers, concurrency groups, test matrices and the Makefile;
- the `.github/` manifests (`labeler.yml`, `actionlint.yaml`, `CODEOWNERS`, `dependabot.yml`, `zizmor.yml`, and `labels.extra.json` for the labels of its own domain; the labels every repository carries are in `tool/labels.json`);
- the Flutter SDK pin (`.fvmrc`) and the two-lane changelogs;
- any package-specific machinery: a native build, its pins, its `release_hooks.sh`.

Each clone runs `tool/ci/install_hooks.sh` once, which writes the commit-msg and pre-commit hooks into its own `.git/hooks`; each hook calls its tool through `tool/ci_tool.sh` at the package's pin, so an upgrade takes effect with no reinstall.

## The repo guard

The privileged reusable workflows (`triage.yml`, `retry.yml`, `labels.yml`) and `registry-cache-prune.yml` run a job only when `github.event.repository.fork != true`: a fork that enables Actions cannot run them in its own context, and any repository that is not a fork can, whoever owns it. Inside a reusable workflow the context belongs to the caller. This repository's own release and upgrade (`self-release.yml`, `self-upgrade.yml`) and three steps of `pr-checks.yml` that read this repository's own tree run only when `github.repository == 'whuppi/ci'`.

## How this repository proves itself

It uses what it gives a package. `tool/support.yaml` is its own support file: each capability's check, the systems the check runs on, and the rows that run it. `tool/support_matrix` writes the generated lists of `checks.yml` from it (one rows block per row class, and one more block per class for the walk rows) and `docs/SUPPORT.md`. `make support` fails when one of them was edited by hand.

A check is a script beside its capability and a make target, so a developer runs `make check-firefox` on a machine that has Firefox. On a runner a row runs through this repository's own `row`, in a small package beside the checkout (`tool/ci/self_package.sh`). `row` sets the machine up from the row's keys, then runs the check, the way a package's row runs a test.

| When | What runs |
|---|---|
| every push of a pull request that is no draft, and "Ready for review" | the static checks, and every base and portability row, on every system |
| a draft pull request | the static checks; no row |
| a pull request with the label `test-pairwise` or `test-all` | also the pairwise rows, once the base rows succeeded; a label asks for the commits it was added to, so a push of new commits takes it off (`triage.yml`) and runs without it |
| the weekly run | every base and portability row, on the runner images of the week |
| the monthly run, or a manual run | every row of every class; the rarer classes wait for the base rows and run whatever it concluded |
| any run, for the walk rows (one per value of a table's `walk_by` column, on any runner) | `rows-<class>-one-at-a-time` jobs, gated like the class's job, with `strategy.max-parallel: 1`: one machine works at a time through a walk. The other rows of a scarce runner run in their class's job as before |

Inside `actions/`, every ref to this repository says `@main`, so a pull request here would test `main`'s copy of a nested action. `checks.yml` therefore checks the repository out a second time, turns those refs into local paths with `tool/ci/local_refs.sh`, and runs a fixture package's row through that copy of `actions/row`.

## Merge rules

A pull request into a protected branch merges when it has all three:

- the required checks, the gate jobs of the package's workflows, from the ruleset that `tool/ci/print_ruleset.sh` prints;
- the approvals `.github/reviews.yml` states: `approvals` approving reviews, and with `code_owners: true` the approval of a code owner for every path the pull request touches; with `dismiss_stale: true` a new push dismisses the approvals given before it;
- a ruleset that refuses a force push and a delete of the branch (`non_fast_forward`, `deletion`), and takes one merge method.

The merge method is the branch's. A feature pull request into `dev` (or `main`) is squash-merged: its branch is thrown away, so its commits need not live on. A promotion into the production branch (`prod`, or the name a caller gives `pull-request.yml`'s `prod-branch`) is merged with a merge commit: both branches live on, and the merge commit makes the production branch's history hold the development branch's, so the next promotion compares only the new commits. A squash there writes a new commit that git does not know holds the same work, so the two branches split, and a later promotion conflicts on lines the two sides already agree on. A repository with branches between them (`dev`, `staging`, `prod`) merges each promotion with a merge commit too. The tool prints a ruleset for each branch: the production branch's allows merge commits only, and every other branch's allows squash merges only, so GitHub offers no other button and the required-checks job fails a branch whose live rule allows another.

Who reviews: the code owners that `.github/CODEOWNERS` names, which is the repository's maintainers team for most paths and the repository owner for the supply-chain paths (`.github`, `actions`, `tool`, `Makefile`); and the review bot, `slopfairy`, which approves as one of the two approvals in `whuppi/ci` today.

A ruleset is named "merge rules: <branch>", and is found by the rules it holds, never by its name. The bypass cannot be checked from a pull request: the pull request's token cannot read it, so the required-checks job compares the rules and not the bypass; the person who applies the ruleset applies the printed one whole.

Who is exempt: the repository admin role, which the ruleset lets bypass its rules on every branch, always. This is the ruleset form of classic protection's `enforce_admins: false`: an admin can still push a repair that the rules would refuse. The tool prints the bypass, so applying the ruleset never depends on someone adding it by hand.

Where the count lives: `.github/reviews.yml`, in the repository it governs. A repository with a CODEOWNERS file and no `reviews.yml` is refused, naming the file: no default stands in for the decision. A repository with neither requires no review, and still gets a `pull_request` rule, which carries the merge method. The file's three review keys and the branch's merge method are the only inputs of the `pull_request` rule the tool prints; its `environments:` map is the subject of the next part.

Adding a maintainer: add them to the team that `CODEOWNERS` names. Neither the file nor the ruleset changes, so the team is the one place a person is added.

### Releases wait for a person

The same file states who approves each environment that a workflow names:

```yaml
environments:
  release: { reviewers: [chaudharydeepanshu] }   # whuppi/ci
  dev:  { reviewers: none, why: "a prerelease" }
  prod: { reviewers: [my-org/maintainers], branches: [prod], self_review: false }
```

- `reviewers` is one to six users or teams (`<org>/<team-slug>`), or `none` with a one-line `why`. In a public repository the production environment, the one of the production branch (`PROD_BRANCH`, the `prod-branch` input, default `prod`), may not say `none`. `branches`, optional, limits the branches that may deploy; `self_review`, true when absent, says whether the person who started a run may approve it. The administrators' bypass is off in every environment.
- **Nothing is assumed.** The workflow lint refuses an environment that a job names, or a branch that a call of `release.yml` passes, and the file does not state. For `environment: ${{ github.ref_name }}` in a workflow that only a person starts it asks that the file states an environment, since another name shows in the live comparison. It refuses a job that publishes or deploys, whatever its file is called, that neither names a stated environment nor needs a job that does.
- **Applying them is a person's act,** with an admin token: `tool/ci/print_environments.sh` prints the calls, which set the reviewers, the branch limit and the administrators' bypass to off. A second application of an unchanged file changes nothing. `tool/ci/check_environments.sh` compares GitHub with the file with a token that may only read. The `Required checks` job of a pull request compares every environment in both directions, so one that exists and the file does not state fails too. The first job of a release compares the one environment it uses, before anything is written. The secrets store refuses to set a secret in an environment that differs from the file, and never creates a bare one.
- **A release's Mac jobs are rows.** A check names the workflow in `also_in` or `only_in` and the support tool writes its rows there ([Rows in a workflow of yours](../tool/support_matrix/README.md#rows-in-a-workflow-of-yours)), as into any workflow of a package's, so the one switch decides where a release compiles and accepts too. The workflow lint refuses a Mac label written by hand in any workflow.
- **One approval, before the first write.** The release job of `release.yml` holds the tag, the GitHub release, the install notes and the upload, and waits for the branch-named environment. A refusal costs no version number.
- **A private repository** is judged by what GitHub holds there, never by the plan's name. The organization is on the free plan, which gives a private repository no approval: the file says `reviewers: none` with a `why`, the production environment too, a notice says that no person approves and prints the why, and the release runs as any other. A file that names reviewers which GitHub does not hold there is refused before anything is written: make the repository public, state `reviewers: none` with a reason, or take a plan that holds reviewers in private repositories. Where the live setting holds them, it is compared like a public repository's.

## Setting up

### This repository, once

This is the sequence for the repository `whuppi/ci` itself. Another owner who forks it repeats the steps with their own names.

A fork is not promised a release of its own: the internal references say `whuppi/ci` on purpose, because the tag is the compatibility unit. A fork that releases itself edits `tool/ci/check_internal_refs.sh` (the guard that insists on that exact name), `tool/ci/release_hooks.sh` (the stamp that rewrites it at release) and the `self-*` workflows.

1. Create the repository, push `main`, state its `release` environment under `environments:` in `.github/reviews.yml`, make it with `bash tool/ci/print_environments.sh . | bash` (an admin token), and set the `RELEASE_TOKEN` secret of the `release` environment with `bash tool/ci_tool.sh tool/secrets/secrets.sh set release/RELEASE_TOKEN`, the value on stdin: a fine-grained personal access token for this repository with Contents and Workflows read and write. The secret's declaration and its scope are in `ci.secrets`; the commands are in [`SECRETS.md`](SECRETS.md). Then dispatch `self-release.yml` (or run `make release` locally) to cut `v1.0.0` from the seeded changelog heading, as [`UPDATING.md`](UPDATING.md) says.
2. Organization Actions access: if the repository is private, set Settings → Actions → Access to "Accessible from repositories in the whuppi organization". A public repository needs nothing.

### A package that consumes it

1. State the `dev` and `prod` environments under `environments:` in `.github/reviews.yml` ([Releases wait for a person](#releases-wait-for-a-person)), make them with `bash .ci-tool/tool/ci/print_environments.sh . | bash` (an admin token), and set the `PUB_CREDENTIALS` secret in each environment; `release.yml` takes it as its secret `pub-credentials`. The caller of `release.yml` grants `contents: write` and `actions: read`, and the caller of `pull-request.yml` grants `actions: read`.
2. Apply the repository rulesets that require the checks of the package's own workflows: `tool/ci/print_ruleset.sh` prints them from the tree, one a line, and the README's "What a merge needs" gives the one `gh api` command (whuppi's packages require their two gates, `gate: Checks into <branch>` and `gate: Pull request into <branch>`, and no job name of a reusable workflow). Classic branch protection is not used: a pull request's own token can read rulesets, and the `Required checks` job of `pull-request.yml` compares the required checks and the `pull_request` rule with the tree in both directions. [Merge rules](#merge-rules) says what each part of the ruleset means.
3. Give Dependabot one pull request a month, which it does not rebase: it cannot open a draft, so each of its pull requests starts every row. In `.github/dependabot.yml`, with the folders of your `pubspec.yaml` files:

   ```yaml
   version: 2
   updates:
     - package-ecosystem: pub
       directories: ["/", "/example"]
       schedule: { interval: monthly }
       open-pull-requests-limit: 1
       rebase-strategy: disabled
       groups: { all: { patterns: ["*"] } }
   ```

4. Dispatch the labels workflow once. It syncs the repository to `tool/labels.json` and a package's own `labels.extra.json` in its `.github` folder, in any repository that is not a fork (see *The repo guard*).
5. If the repository takes the shared pull request review bot, give the bot access: add the repository to the bot's organization team with push (`gh api orgs/whuppi/teams/slopfairy-bot/repos/whuppi/<repo> -X PUT -f permission=push`), install the bot's GitHub App on the repository (org Settings → GitHub Apps → the app → Configure; the REST install endpoint is organization-owner-only, so this is a web step), and add `.github/slopfairy.yml`, starting from a copy of another package's file of the same kind. Without the team and the app the bot cannot see the repository's pull requests. Skip this step when the repository takes no review bot.

### Steady state

A merged changelog pull request here makes `self-release.yml` cut `vX.Y.Z`. Each repository's Dependabot then opens one grouped pull request that bumps every whuppi/ci pin. Its CI runs like any pull request's: the fast gate, and the base and portability rows. When the release touches the rarer rows, add `test-pairwise` or `test-all` and re-run all jobs once the run has ended. Merge when green. Repositories upgrade independently, and old pins keep working.
