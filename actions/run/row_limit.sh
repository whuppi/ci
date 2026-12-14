#!/usr/bin/env bash
# Runs the host command that runs a row's make target under the row's time limit:
# the row's timeout, in minutes, less the time setup used, less the reserve for the
# post steps and the log upload that follow the target. The one home for that
# arithmetic: direct.sh, run_row_in_vm.sh and the emulator's and Windows' run
# commands all call it. A command that outlasts the limit ends with 124 and a line
# that names the target; its output and status are otherwise the command's own.
#
#   row_limit.sh <command> [args...]
#
# Env: ROW_MAKE (the target), ROW_TIMEOUT (the row's timeout, in minutes),
# INPUTS_ENV_FILE (the env-file output of actions/setup, which holds setup's start
# clock). A row with no timeout, a run with no start clock, or no time left is
# refused before the command runs.
#
# Override for the offline test (row_limit_test.sh); its default is what a runner
# uses, so nothing changes when it is unset:
#   RUN_RESERVE_LIMIT   seconds kept back for the post steps (default 60)
: "${RUN_RESERVE_LIMIT:=60}"   # the post steps and the log upload after the target
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/wait_lib.sh"

if [ -z "${ROW_TIMEOUT:-}" ]; then
  echo "::error::row: the row has no 'timeout' key, so its make target has no time limit; give the row a timeout in minutes" >&2
  exit 1
fi
start="$(sed -n 's/^export SETUP_START_CLOCK=//p' "${INPUTS_ENV_FILE:-/dev/null}" 2>/dev/null | tail -n 1 || true)"
if [ -z "$start" ]; then
  echo "::error::row: setup's start clock is not in the run's env file, so the make target has no start to count its time from" >&2
  exit 1
fi
left="$(awk -v t="$ROW_TIMEOUT" -v s="$start" -v n="$(clock_at)" -v r="$RUN_RESERVE_LIMIT" \
  'BEGIN { printf "%.3f\n", t * 60 - (n - s) - r }')"
if ! awk -v l="$left" 'BEGIN { exit !(l > 0) }'; then
  echo "::error::row: setup used the row's $ROW_TIMEOUT-minute timeout before the make target could start, so no time is left for it" >&2
  exit 1
fi

BOUNDED_SUBJECT="row make ${ROW_MAKE:-?}" bounded "$left" "$@"
