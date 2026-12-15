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
# In the environment:
#   RUNNER_TEMP     the folder of the file
#   RUST_ENV_FILE   the rust capability's env file, or empty: a line that
#                   sources it is written when it is set
#   RESULT_FILE     the file that receives file=<path>
# The file is always written, empty when nothing set it up.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

file="$(run_env_file)" || { echo "::error::setup: RUNNER_TEMP names no folder, so this run has no env file" >&2; exit 1; }
# Made when nothing has written it yet, never cleared: write_result may have
# put a capability's results in it already.
[ -e "$file" ] || : > "$file"
if [ -n "${RUST_ENV_FILE:-}" ]; then
  printf '. %q\n' "$RUST_ENV_FILE" >> "$file"
fi
write_result file "$file"
