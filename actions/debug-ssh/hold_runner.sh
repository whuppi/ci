#!/usr/bin/env bash
# Holds the runner for SSH: waits until the stop file exists or INPUTS_HOLD_MINUTES minutes
# have passed, whichever comes first.
#
# Env: INPUTS_HOLD_MINUTES (minutes, a whole number), GITHUB_REPOSITORY and GITHUB_RUN_ID (named
# in the line it prints, for tool/debug-ssh/connect.sh).
#
# Overrides for the offline test (hold_runner_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   DEBUG_SSH_STOP_FILE   the file whose existence ends the hold (default /tmp/stop)
#   DEBUG_SSH_HOLD_PAUSE  seconds between two looks (block below, default 10)
: "${DEBUG_SSH_HOLD_PAUSE:=10}"   # seconds between two looks for the stop file
set -eo pipefail

stop="${DEBUG_SSH_STOP_FILE:-/tmp/stop}"

echo "holding up to $INPUTS_HOLD_MINUTES min; connect with tool/debug-ssh/connect.sh ${GITHUB_REPOSITORY} ${GITHUB_RUN_ID} '<host-key line>' (the tunnel step above prints the host-key line)"
end=$(( $(date +%s) + INPUTS_HOLD_MINUTES * 60 ))
while [ ! -f "$stop" ] && [ "$(date +%s)" -lt "$end" ]; do sleep "$DEBUG_SSH_HOLD_PAUSE"; done
