#!/usr/bin/env bash
# Writes the start clock of actions/row-setup into the run's env file, as
# export SETUP_START_CLOCK=<seconds>, so actions/row-run can see how much of the
# row's time setup already used. setup's first step runs this, before any
# capability, so the clock is the step's own start and not the last step's.
# The line is appended and never clears the file: a capability may have written
# its results to it already.
#
# In the environment:
#   RUNNER_TEMP   the folder of the file
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

file="$(run_env_file)" || { echo "::error::setup: RUNNER_TEMP names no folder, so this run has no env file" >&2; exit 1; }
[ -e "$file" ] || : > "$file"  # passes: a file that exists already is left as it is
printf 'export SETUP_START_CLOCK=%s\n' "$(clock_at)" >> "$file"
