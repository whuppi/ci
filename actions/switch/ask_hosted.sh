#!/usr/bin/env bash
# Asks the API for the claim of this job's row and writes whether the hosted
# job runs it (decide_hosted.sh decides).
#
# Env: REPOSITORY (owner/name), RUN_ID, CLAIM (the claim's name), GH_TOKEN for
# the gh command, which is $GH (default gh) so the offline test runs.
# Result, written to the file RESULT_FILE names: `run`, true or false.
# Usage: ask_hosted.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

gh_command="${GH:-gh}"
claims="$($gh_command api "repos/${REPOSITORY:-}/actions/runs/${RUN_ID:-}/artifacts?name=${CLAIM:-}&per_page=1" --jq '.total_count' 2>/dev/null)" || claims=""
IFS=$'\t' read -r word why <<< "$(CLAIMS="$claims" bash "$here/decide_hosted.sh")"
if [ "$word" = leave ]; then
  echo "switch: this job leaves the row: $why"
  write_result run false
else
  echo "switch: this job runs the row on the hosted machine: $why"
  write_result run true
fi
