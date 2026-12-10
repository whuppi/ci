#!/usr/bin/env bash
# Holds the runner for SSH: waits until the stop file exists or HOLD minutes
# have passed, whichever comes first.
#
# Env: HOLD (minutes, a whole number), GITHUB_REPOSITORY and GITHUB_RUN_ID (named
# in the line it prints, for tool/debug-ssh/connect.sh).
#
# Overrides for the offline test (hold_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   DEBUG_SSH_STOP_FILE   the file whose existence ends the hold (default /tmp/stop)
#   DEBUG_SSH_HOLD_POLL   seconds between two looks (default 10)
set -eo pipefail

stop="${DEBUG_SSH_STOP_FILE:-/tmp/stop}"
poll="${DEBUG_SSH_HOLD_POLL:-10}"

echo "holding up to $HOLD min; connect with tool/debug-ssh/connect.sh ${GITHUB_REPOSITORY} ${GITHUB_RUN_ID}"
end=$(( $(date +%s) + HOLD * 60 ))
while [ ! -f "$stop" ] && [ "$(date +%s)" -lt "$end" ]; do sleep "$poll"; done
