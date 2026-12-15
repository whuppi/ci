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
# INPUTS_ENV_FILE (the env-file output of actions/row-setup, which holds setup's start
# clock), ROW_HUNG (the row's hung target, empty for none). A row with no timeout,
# a run with no start clock, or no time left is refused before the command runs.
# With ROW_HUNG set, the command's last argument must end with ROW_MAKE, bare or
# in double quotes, after the start of the argument or a space. A command that
# ends at its limit is run once more with that ending replaced by ROW_HUNG in the
# same form; the row's status stays 124.
#
# Override for the offline test (row_limit_test.sh); its default is what a runner
# uses, so nothing changes when it is unset:
#   ROW_RUN_RESERVE_LIMIT   seconds kept back for the post steps (default 60)
#   ROW_RUN_HUNG_LIMIT      seconds the hung target may run, kept back from the row (default 120)
: "${ROW_RUN_RESERVE_LIMIT:=60}"   # the post steps and the log upload after the target
: "${ROW_RUN_HUNG_LIMIT:=120}"   # the row's hung target reads the files the target wrote
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/wait_lib.sh"

if [ -z "${ROW_TIMEOUT:-}" ]; then
  echo "::error::row: the row has no 'timeout_minutes' key, so its make target has no time limit; give the row a timeout in minutes" >&2
  exit 1
fi
start="$(sed -n 's/^export SETUP_START_CLOCK=//p' "${INPUTS_ENV_FILE:-/dev/null}" 2>/dev/null | tail -n 1 || true)"
if [ -z "$start" ]; then
  echo "::error::row: setup's start clock is not in the run's env file, so the make target has no start to count its time from" >&2
  exit 1
fi
hung_reserve=0
if [ -n "${ROW_HUNG:-}" ]; then
  last=""
  for last; do :; done
  q='"'
  bare="$ROW_MAKE"
  quoted="$q$ROW_MAKE$q"
  if [ "$last" = "$bare" ] || [[ "$last" == *" $bare" ]]; then
    hung_end="$bare"
    hung_word="$ROW_HUNG"
  elif [ "$last" = "$quoted" ] || [[ "$last" == *" $quoted" ]]; then
    hung_end="$quoted"
    hung_word="$q$ROW_HUNG$q"
  else
    echo "::error::row: the row names the hung target ${ROW_HUNG}, but its command's last argument (${last}) does not end with the row's target ${ROW_MAKE:-?}, bare or in double quotes, so the hung run cannot take its place" >&2
    exit 1
  fi
  hung_last="${last%"$hung_end"}$hung_word"
  hung_reserve="$ROW_RUN_HUNG_LIMIT"
fi
left="$(awk -v t="$ROW_TIMEOUT" -v s="$start" -v n="$(clock_at)" -v r="$ROW_RUN_RESERVE_LIMIT" -v h="$hung_reserve" \
  'BEGIN { printf "%.3f\n", t * 60 - (n - s) - r - h }')"
if ! awk -v l="$left" 'BEGIN { exit !(l > 0) }'; then
  if [ -n "${ROW_HUNG:-}" ]; then
    echo "::error::row: setup used the row's $ROW_TIMEOUT-minute timeout before the make target could start, and the hung target's $ROW_RUN_HUNG_LIMIT-second reserve is kept back, so no time is left for it" >&2
  else
    echo "::error::row: setup used the row's $ROW_TIMEOUT-minute timeout before the make target could start, so no time is left for it" >&2
  fi
  exit 1
fi

status=0
BOUNDED_SUBJECT="row make ${ROW_MAKE:-?}" bounded "$left" "$@" || status=$?
if [ "$status" -eq 124 ] && [ -n "${ROW_HUNG:-}" ]; then
  hung_cmd=("${@:1:$#-1}" "$hung_last")
  echo "::group::row hung $ROW_HUNG"
  BOUNDED_SUBJECT="row hung $ROW_HUNG" bounded "$ROW_RUN_HUNG_LIMIT" "${hung_cmd[@]}" || true
  echo "::endgroup::"
fi
exit "$status"
