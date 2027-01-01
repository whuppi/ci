#!/usr/bin/env bash
# Tests: say_x86sim.sh
# Proves say_x86sim.sh offline: the line names the iOS version from the row's env file and
# the pinned x86Sim, in the log and on the summary page, and says that it is no Mac's
# simulator; with no env file or no version it says that no phone was booted.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/versions.env"
dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf 'export IOS_SIMULATOR_VERSION=26.5\n' > "$dir/env.sh"
: > "$dir/summary"
INPUTS_ENV_FILE="$dir/env.sh" GITHUB_STEP_SUMMARY="$dir/summary" bash "$here/say_x86sim.sh" > "$dir/out"
line="x86sim: iOS 26.5 by x86Sim $X86SIM_VERSION on Linux, not Apple's simulator on a Mac"
grep -Fx -- "$line" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the log lacks the line"; }
grep -Fx -- "$line" "$dir/summary" > /dev/null || fail "the summary lacks the line"
ok "the line names the version and the x86Sim, in the log and the summary"

for file in "" "$dir/none.sh"; do
  INPUTS_ENV_FILE="$file" GITHUB_STEP_SUMMARY='' bash "$here/say_x86sim.sh" > "$dir/out"
  grep -F "iOS (no phone was booted) by x86Sim" "$dir/out" > /dev/null || fail "no env file: $(cat "$dir/out")"
done
ok "a row with no phone says so"
echo "say_x86sim_test: all cases pass"
