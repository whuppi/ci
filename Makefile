# Local gates for the whuppi/ci repo itself. CI mirrors these in self-check.yml.
SHELL := /usr/bin/env bash

.PHONY: check test-tools test-support-browser hooks lint-shell lint-actions lint-architecture pins-check release

DART ?= dart
export DART

check: lint-shell lint-actions test-tools

# The offline tests of tool/ci scripts that run offline.
test-tools:
	bash tool/ci/absorbed_failures_test.sh
	bash tool/ci/apt_install_test.sh
	python3 mac-runner/runner_test.py
	bash tool/ci/check_changelog_shape_test.sh
	bash tool/ci/pins_test.sh
	bash tool/ci/upgrade_lib_test.sh
	bash tool/ci/shared_pins_test.sh
	bash tool/ci/browser_urls_test.sh
	bash tool/ci/upgrade_availability_test.sh
	bash tool/ci/release_gate_test.sh
	bash actions/make-target/defaults_test.sh
	bash actions/run/check_make_args_test.sh
	bash actions/matrix-filter/decide_test.sh
	bash actions/matrix-filter/classes_test.sh
	bash actions/run/compose_test.sh
	bash actions/run/direct_test.sh
	bash actions/debug-ssh/open_tunnel_test.sh
	bash actions/debug-ssh/write_session_env_test.sh
	bash actions/debug-ssh/hold_runner_test.sh
	bash actions/capabilities/android-emulator/image_version_test.sh
	bash actions/capabilities/android-emulator/adb_start_test.sh
	bash actions/capabilities/android-emulator/emulator_version_test.sh
	bash actions/capabilities/android-emulator/emulator_test.sh
	bash actions/capabilities/android-emulator/teardown_watchdog_test.sh
	bash actions/capabilities/android-emulator/windows_emulator_test.sh
	bash actions/capabilities/android-emulator/image_tag_test.sh
	bash actions/resolve-runners/resolve_runners_test.sh
		bash actions/setup/write_env_file_test.sh
	bash tool/support/lock_test.sh
	bash actions/capabilities/ios-simulator/launch_watchdog_test.sh
	bash actions/capabilities/fat-volume/make_volume_test.sh
	bash actions/capabilities/firefox/install_firefox_test.sh
	bash actions/capabilities/chrome/install_chrome_test.sh
	bash actions/capabilities/fvm/fvm_test.sh
	bash actions/capabilities/gradle-cache/gradle_cache_test.sh
	bash actions/capabilities/oci-cache/install_oras_test.sh
	bash actions/capabilities/oci-cache/login_registry_test.sh
	bash actions/capabilities/oci-cache/resolve_cache_ref_test.sh
	bash actions/capabilities/oci-cache/restore_cache_test.sh
	bash actions/capabilities/oci-cache/save_cache_test.sh
	bash actions/capabilities/rust/rust_test.sh
	bash actions/capabilities/prebuilt/prebuilt_test.sh
	bash actions/capabilities/linux-vm/boot_vm_test.sh
	bash actions/capabilities/linux-vm/run_in_vm_test.sh
	bash actions/capabilities/linux-vm/check_row_for_vm_test.sh
	bash actions/capabilities/linux-vm/run_row_in_vm_test.sh
	bash tool/ci/local_refs_test.sh
	bash tool/ci/lint_architecture_test.sh
	bash actions/release-tool/run_release_test.sh
	bash tool/ci/unattended_failures_test.sh
	bash tool/ci/unpack_zip_test.sh
	bash tool/ci/web_driver_test.sh
	bash tool/ci/resolve_row_test.sh
	bash tool/ci/capability_lib_test.sh
	bash tool/ci/words_guard_test.sh
	bash tool/words_guard.sh
	@if command -v $${DART%% *} >/dev/null 2>&1; then bash tool/ci/web_report_check_test.sh; else echo "note: no Dart SDK ($$DART); CI runs tool/ci/web_report_check_test.sh"; fi
	@if command -v $${DART%% *} >/dev/null 2>&1; then cd tool/support && $(DART) pub get && $(DART) analyze --fatal-infos . && $(DART) test; else echo "note: no Dart SDK ($$DART); CI runs the support gate's tests"; fi

# The architecture of the actions: logic in scripts with tests, every row key
# and every capability decided. tool/ci/lint_architecture.sh says each rule.
lint-architecture:
	bash tool/ci/lint_architecture.sh

# The support probe asks a real Chrome about every outside call of a model's
# lock. Not part of `check`: it needs Chrome.
test-support-browser:
	cd tool/support && $(DART) pub get && $(DART) test -p chrome test/probe_browser_test.dart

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

# This repo uses its own canonical hooks directly (the same files stamped into
# every consumer's .githooks/). Run once after cloning. Idempotent.
hooks:
	@git config core.hooksPath hooks
	@echo "✓ git hooks active (core.hooksPath → hooks)"

# Shell portability + correctness (shellcheck + bash 3.2 + BSD scans).
lint-shell:
	bash tool/lint_shell.sh

# Workflow + composite-action YAML parse, then actionlint + zizmor if present.
# Each external tool degrades to a note when missing — CI enforces the full set.
lint-actions:
	@files=$$(git ls-files '.github/workflows/*.yml' 'actions/*/action.yml' 'actions/*/*/action.yml'); \
	if command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' >/dev/null 2>&1; then \
	  python3 -c 'import sys, yaml; [yaml.safe_load(open(f)) for f in sys.argv[1:]]; print("YAML parse: OK (%d files)" % (len(sys.argv)-1))' $$files; \
	elif command -v yq >/dev/null 2>&1; then \
	  for f in $$files; do yq -e '.' "$$f" >/dev/null || exit 1; done; echo "YAML parse: OK (yq)"; \
	else \
	  echo "no python3+yaml or yq — CI enforces the YAML parse"; \
	fi
	@command -v actionlint >/dev/null 2>&1 && { actionlint -color && echo "actionlint: OK"; } || echo "actionlint not installed — CI enforces it"
	@if command -v pipx >/dev/null 2>&1; then source tool/versions.env && pipx run "zizmor==$$ZIZMOR_VERSION" --persona=auditor .github/ actions/; else echo "pipx/zizmor not installed — CI enforces it"; fi

# HEAD every pinned asset — flags a pruned pin before it breaks a build.
pins-check:
	bash tool/ci/upgrade.sh check-availability
