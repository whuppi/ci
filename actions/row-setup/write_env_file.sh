#!/usr/bin/env bash
# Writes the run's one env file, $RUNNER_TEMP/run-env.sh, and names it in the
# file RESULT_FILE names as file=<path> (the action sets it to GITHUB_OUTPUT).
#
# Capabilities may not write GITHUB_ENV, so what a make target must see goes
# into this file; actions/row-run sources it before the target. A capability's own
# results are already in it: write_result of tool/ci/capability_lib.sh appends
# an export line for each as the capability runs, under the name of its folder
# and key. This script, the last step of actions/row-setup, adds only what is not a
# capability result — the path of the file the rust capability wrote its cargo
# settings to, which another action made — and never clears the rest.
#
# On Windows it also points TEMP and TMP at a folder under RUNNER_TEMP. The
# image keeps the user's temp folder on C:, while the workspace and RUNNER_TEMP
# are on D:; measured on windows-2025-vs2026, a write and rename of a small file
# took 4.5 ms on C: against 0.5 ms on D:, so every test that makes its files in
# the temp folder ran on the slower disk.
#
# In the environment:
#   RUNNER_TEMP     the folder of the file
#   RUST_ENV_FILE   the rust capability's env file, or empty: a line that
#                   sources it is written when it is set
#   RESULT_FILE     the file that receives file=<path>
#   RUNNER_OS       the runner's system; Windows moves TEMP and TMP
# The file is always written, empty when nothing set it up.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

file="$(run_env_file)" || { echo "::error::setup: RUNNER_TEMP names no folder, so this run has no env file" >&2; exit 1; }
# Made when nothing has written it yet, never cleared: write_result may have
# put a capability's results in it already.
[ -e "$file" ] || : > "$file"  # passes: a file that exists already is left as it is
if [ -n "${RUST_ENV_FILE:-}" ]; then
  printf '. %q\n' "$RUST_ENV_FILE" >> "$file"
fi
if [ "${RUNNER_OS:-}" = Windows ]; then
  temp="$RUNNER_TEMP/tmp"
  mkdir -p "$temp"
  printf 'export TEMP=%q\nexport TMP=%q\n' "$temp" "$temp" >> "$file"
fi
write_result file "$file"
