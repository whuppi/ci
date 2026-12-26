# Local gates for the whuppi/ci repo itself. CI mirrors these in checks.yml.
SHELL := /usr/bin/env bash

# check-linux-packages is a pattern target; make would take a folder of that name for it.
.PHONY: support support-write check-rust-vm check-row check-sdk-floor check-unpack-zip check-phone-browser check-chrome-floor check-firefox-floor check-internal-refs check-title check-commit-people check test-guards test-tools test-dart-tools test-support-browser hooks lint-shell lint-actions pins-check release check-ios-simulator check-ios-runtimes

DART ?= dart
export DART
# The package whose rows run this repository's checks; a package's Makefile names it.
PACKAGE_ROOT ?= $(CURDIR)
# The tools this repository's own checks run come from its own tree, never a fetch.
export CI_TOOL_ROOT ?= $(CURDIR)

check: test-guards lint-shell lint-actions support test-tools test-dart-tools

# The changelog's shape: one sentence per bullet, the word limits, the order of
# the kinds and the lead length, as docs/CHANGELOG_STANDARD.md says.
test-guards:
	@bash tool/check_changelog_shape.sh

# The offline shell tests of this repository: each *_test.sh that git lists
# (tracked or new), in path order, one at a time; the first failure stops the run.
# Then the Python test and the words guard on this repository. A new test is
# picked up by its name.
test-tools:
	@set -e; list=$$(git ls-files -co --exclude-standard '*_test.sh') || { echo "cannot list the tests: git ls-files failed" >&2; exit 1; }; \
	[ -n "$$list" ] || { echo "cannot list the tests: git lists no *_test.sh" >&2; exit 1; }; \
	for t in $$(printf '%s\n' "$$list" | sort); do [ -f "$$t" ] || continue; echo "── $$t"; bash "$$t"; done
	python3 mac-runner/runner_test.py
	bash tool/words_guard.sh

# The Dart suites of tool/support_matrix and tool/doc_samples, one after the
# other. They need a Dart SDK, and a job of their own in checks.yml: they take
# as long as everything in test-tools.
test-dart-tools:
	@command -v $${DART%% *} >/dev/null 2>&1 || { echo "cannot run the Dart suites: no Dart SDK ($$DART); install it or set DART" >&2; exit 1; }
	@cd tool/support_matrix && $(DART) pub get && $(DART) analyze --fatal-infos . && $(DART) test
	@cd tool/doc_samples && $(DART) pub get && $(DART) analyze --fatal-infos . && $(DART) test

# A capability's own check, on a machine that has the capability (a runner after
# the capability set it up, or a developer's own): `make check-firefox` runs
# actions/capabilities/firefox/check_firefox.sh.
check-%:
	@bash actions/capabilities/$*/check_$(subst -,_,$*).sh

# Checks whose script is not a capability's.
check-rust-vm:
	@bash actions/capabilities/rust/check_rust_vm.sh
# Rewrites the machine's package mirror list (sudo): `not_in_check` in tool/support.yaml.
check-silent-mirror:
	@bash actions/capabilities/linux-packages/leave_silent_mirror.sh
# One stage of the CocoaPods cache round trip: PODS_CACHE_STAGE is the stage's value (tool/support.yaml).
check-pods-cache:
	@cd "$(PACKAGE_ROOT)" && bash "$(CURDIR)/actions/capabilities/pods-cache/check_pods_stage.sh" "$(PODS_CACHE_STAGE)"
# One stage of the registry-cache round trip: REGISTRY_CACHE_STAGE is the stage's value (tool/support.yaml).
check-registry-cache:
	@bash actions/capabilities/registry-cache/check_round_trip.sh "$(REGISTRY_CACHE_STAGE)"
# The rust and artifact-cache checks of a row's package, run in the package root that
# PACKAGE_ROOT names. The capabilities' results reach here as environment
# variables (RUST_ENGINE_REV, RUST_ENV_FILE, RUST_TARGET_DIR_FILE,
# ARTIFACT_CACHE_CACHE_HIT); the engine's artifact name is the fixture crate's.
check-rust:
	@cd "$(PACKAGE_ROOT)" && RUST_ENGINE_GLOB=fixture_engine bash "$(CURDIR)/actions/capabilities/rust/check_rust.sh" && ARTIFACT_CACHE_FILE=out/artifact.txt ARTIFACT_CACHE_CONTENT=built bash "$(CURDIR)/actions/capabilities/artifact-cache/check_artifact_cache.sh"
check-row:
	@bash actions/row/check_row.sh
check-sdk-floor:
	@bash actions/capabilities/fvm/check_sdk_floor.sh
check-unpack-zip:
	@bash tool/ci/check_unpack_zip.sh
check-phone-browser:
	@bash tool/ci/check_phone_browser.sh
# The iOS simulator row: the device the capability booted is checked. IOS_SIMULATOR_UDID,
# IOS_SIMULATOR_VERSION and IOS_SIMULATOR_RUNTIME reach this target from the
# capability's results. The other runtimes of the table, 15.5 among them, are
# run by the walk rows below, each walk on one fresh Mac.
check-ios-simulator:
	@bash actions/capabilities/ios-simulator/check_ios_simulator.sh
# One walk of runtimes.txt, run in order on one Mac: the rows of the model's
# `runtime` factor pass RUNTIMES. A walk takes its class from the ends of its
# table (the support tool computes it). A walk row runs one machine at a time,
# in the rows-<class>-one-at-a-time jobs.
check-ios-runtimes:
	@RUNTIMES="$(RUNTIMES)" bash actions/capabilities/ios-simulator/boot_runtimes.sh
# A floor build: the major is read from the pin file the row's package gives
# (CHROME_FLOOR_PINS, FIREFOX_FLOOR_PINS), so the check asks for the build the
# capability installed from that file.
check-chrome-floor:
	@CHROME_FLOOR="$$(sed -n 's/^CHROME_FLOOR_VERSION="\([0-9]*\)\..*/\1/p' "$(CHROME_FLOOR_PINS)")" CHROME_FLOOR_PINS="$(CHROME_FLOOR_PINS)" bash actions/capabilities/chrome/check_chrome.sh
check-firefox-floor:
	@FIREFOX_FLOOR="$$(sed -n 's/^FIREFOX_FLOOR_VERSION="\([0-9]*\)\..*/\1/p' "$(FIREFOX_FLOOR_PINS)")" FIREFOX_FLOOR_PINS="$(FIREFOX_FLOOR_PINS)" bash actions/capabilities/firefox/check_firefox.sh
check-internal-refs:
	@bash tool/ci/check_internal_refs.sh
check-title:
	@bash tool/ci/check_title.sh
# Who authored the commits of the branch, as the job of pull-request.yml judges a pull
# request's: BASE is the branch the pull request is for.
BASE ?= origin/main
check-commit-people:
	@bash tool/ci/check_commit_people.sh --range $(BASE) HEAD

# The support file of this repository against what was generated from it:
# the lists of checks.yml and docs/SUPPORT.md. `make support-write` rewrites them.
support:
	@bash tool/support_matrix/support.sh check
support-write:
	@bash tool/support_matrix/support.sh write

# The support probe asks a real Chrome about every outside call of a model's
# lock: the row of the chrome capability (tool/support.yaml), run in this checkout.
check-support-browser:
	cd tool/support_matrix && $(DART) pub get && $(DART) test -p chrome test/probe_browser_test.dart

# Cut a release LOCALLY (manual fallback — self-release.yml is the normal
# path). Runs the SAME shared tool/ci/release.sh the workflow runs; the
# internal-ref stamp is the release_stamp_tree hook in tool/ci/release_hooks.sh.
# Uses your own credentials (they carry the workflows scope the stamped push
# needs). Detaches HEAD so the stamp never lands on main, then returns.
# Run from an up-to-date main after merging the changelog PR.
release:
	@[ -z "$$(git status --porcelain)" ] || { echo "working tree not clean — commit or stash first"; exit 1; }
	@current=$$(git branch --show-current); \
	git checkout --detach -q; \
	GITHUB_REPOSITORY=whuppi/ci GH_TOKEN=$$(gh auth token) BRANCH=main bash tool/ci/release.sh --discover; \
	rc=$$?; git checkout -q "$$current"; exit $$rc

# Installs the commit-msg and pre-commit hooks into this clone's .git/hooks, the
# way a package installs them: the tool runs from this tree (CI_TOOL_ROOT=.).
# Run once after cloning. Idempotent.
hooks:
	@CI_TOOL_ROOT=. bash tool/ci_tool.sh tool/ci/install_hooks.sh

# Shell portability + correctness (shellcheck + bash 3.2 + BSD scans).
lint-shell:
	bash tool/lint_shell.sh

# Workflow + composite-action YAML parse, then actionlint + zizmor if present,
# then the shape of the workflows and actions (tool/lint_workflows.sh), then
# this repository's own rules for an action (tool/ci/lint_actions.sh).
# A missing tool is a failure that names it: a check never passes by skipping.
lint-actions:
	@files=$$(git ls-files -co --exclude-standard '.github/workflows/*.yml' 'actions/*/action.yml' 'actions/*/*/action.yml' | while IFS= read -r f; do [ -f "$$f" ] && echo "$$f"; done); \
	if command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' >/dev/null 2>&1; then \
	  python3 -c 'import sys, yaml; [yaml.safe_load(open(f)) for f in sys.argv[1:]]; print("YAML parse: OK (%d files)" % (len(sys.argv)-1))' $$files; \
	elif command -v yq >/dev/null 2>&1; then \
	  for f in $$files; do yq -e '.' "$$f" >/dev/null || exit 1; done; echo "YAML parse: OK (yq)"; \
	else \
	  echo "cannot parse the YAML: no python3 with yaml and no yq (brew install yq / snap install yq)" >&2; exit 1; \
	fi
	@command -v actionlint >/dev/null 2>&1 || { echo "cannot run actionlint: it is not installed (brew install actionlint)" >&2; exit 1; }
	@actionlint -color && echo "actionlint: OK"
	@command -v pipx >/dev/null 2>&1 || { echo "cannot run zizmor: pipx is not installed (brew install pipx / apt-get install pipx)" >&2; exit 1; }
	@source tool/versions.env && pipx run "zizmor==$$ZIZMOR_VERSION" --persona=auditor .github/ actions/
	@bash tool/lint_workflows.sh
	@bash tool/ci/lint_actions.sh

# HEAD every pinned asset — flags a pruned pin before it breaks a build.
pins-check:
	bash tool/ci/upgrade.sh check-availability
