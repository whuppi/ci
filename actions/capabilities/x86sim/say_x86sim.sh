#!/usr/bin/env bash
# Says at the end of an x86sim row what ran it, in the log and on the job's summary page.
#
# A row on x86Sim passes or fails like one on a Mac, and nothing else in its log says so.
# actions/row-run runs this step whether the row passed or failed.
#
# In the environment: INPUTS_ENV_FILE, the row's env file, which holds
# IOS_SIMULATOR_VERSION; GITHUB_STEP_SUMMARY, the summary page, when there is one.
#
# Usage: say_x86sim.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
source "$(ci_root)/tool/versions.env"

version=""
if [ -f "${INPUTS_ENV_FILE:-}" ]; then
  # Read in a shell of its own, which keeps the row's other values out of this one.
  version="$(bash -c '. "$1"; printf %s "${IOS_SIMULATOR_VERSION:-}"' _ "$INPUTS_ENV_FILE")"
fi
line="x86sim: iOS ${version:-(no phone was booted)} by x86Sim $X86SIM_VERSION on Linux, not Apple's simulator on a Mac"
echo "$line"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "$line" >> "$GITHUB_STEP_SUMMARY"; fi
