#!/usr/bin/env bash
# Runs the host command that runs a row's make target under the row's time limit:
# the row's timeout, in minutes, less the time setup used, less the reserve for the
# post steps and the log upload that follow the target. The one home for that
# arithmetic: direct.sh, run_row_in_vm.sh and the emulator's and Windows' run
# commands all call it. A command that outlasts the limit ends with 124 and a line
# that names the target; its output and status are otherwise the command's own. At
# the limit the command's whole process group ends, so a browser it started goes
# too, and on a Mac runner the simulator the row booted (IOS_SIMULATOR_UDID of the env
# file) is shut down, which the group does not hold; no other simulator is touched. Before that, a row with an iOS simulator saves what tells how its page was lost
# (ios-simulator/lost_page.sh), since nothing can be read from a phone that is off.
#
#   row_limit.sh <command> [args...]
#
# Env: ROW_MAKE (the target), ROW_TIMEOUT (the row's timeout, in minutes),
# ROW_JOB_TIMEOUT (the job's own limit, in minutes, when the row carries one),
# INPUTS_ENV_FILE (the env-file output of actions/row-setup, which holds setup's start
# clock), ROW_HUNG (the row's hung target, empty for none). A row with no timeout,
# a run with no start clock, or no time left is refused before the command runs.
# With ROW_HUNG set, the command's last argument must end with ROW_MAKE, bare or
# in double quotes, after the start of the argument or a space. A command that
# ends at its limit is run once more with that ending replaced by ROW_HUNG in the
# same form; the row's status stays 124.
#
# The job that holds the row ends later than the row's own limit: a generated row
# carries job_timeout_minutes (tool/support_matrix, reportMinutes) for the job's
# timeout-minutes, so that the steps after a hung target have time to report it.
#
# Overrides for the offline test (row_limit_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   ROW_RUN_RESERVE_LIMIT    seconds of the row's time kept back after the target (default 60)
#   ROW_RUN_HUNG_LIMIT       seconds the hung target may run, kept back from the row (default 120)
#   ROW_RUN_SHUTDOWN_LIMIT   seconds the simulator's shutdown may take (default 60)
#   ROW_RUN_EVIDENCE_LIMIT   seconds the evidence of a lost page may take (default 120)
#   ROW_RUN_AFTER_LIMIT      seconds of the job kept for the steps after this one (default 120)
#   ROW_RUN_LOST_PAGE        the script that saves the evidence (default lost_page.sh of ios-simulator)
: "${ROW_RUN_RESERVE_LIMIT:=60}"   # the post steps and the log upload after the target
: "${ROW_RUN_SHUTDOWN_LIMIT:=60}"   # the simulator's shutdown at the limit
: "${ROW_RUN_EVIDENCE_LIMIT:=120}"   # what a lost page left, at the row's limit
: "${ROW_RUN_AFTER_LIMIT:=120}"   # the uploads and post steps after the shutdown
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

echo "row: make ${ROW_MAKE:-?} has $(awk -v l="$left" 'BEGIN { printf "%.0f", l }') seconds; $(awk -v r="$ROW_RUN_RESERVE_LIMIT" 'BEGIN { printf "%.0f", r }') are kept back for the steps that report it"
status=0
BOUNDED_GROUP=1 BOUNDED_SUBJECT="row make ${ROW_MAKE:-?}" bounded "$left" "$@" || status=$?
# The steps after a hung target are timed, from here to actions/row's last one.
if [ "$status" -eq 124 ]; then
  echo "row: make ${ROW_MAKE:-?} was ended at $(date -u +%T) UTC"
  [ -z "${GITHUB_ENV:-}" ] || echo "ROW_TARGET_ENDED=$(date +%s)" >> "$GITHUB_ENV"
fi
# The evidence comes first: the phone still shows what it showed when the target was
# ended. Its time is the job's, past the row's own limit, less what the hung target, the
# shutdown and the later steps may take; a job with no minutes past its row has none.
# The script gets nine tenths of it, so that it writes what it has before it is ended.
if [ "$status" -eq 124 ] && [ "${GITHUB_ACTIONS:-}" = true ] && grep '^export IOS_SIMULATOR_EVIDENCE=' "$INPUTS_ENV_FILE" > /dev/null; then
  evidence="$(awk -v j="${ROW_JOB_TIMEOUT:-$ROW_TIMEOUT}" -v s="$start" -v n="$(clock_at)" -v e="$ROW_RUN_EVIDENCE_LIMIT" \
    -v k="$ROW_RUN_AFTER_LIMIT" -v d="$ROW_RUN_SHUTDOWN_LIMIT" -v h="$hung_reserve" \
    'BEGIN { left = j * 60 - (n - s) - k - d - h; printf "%.3f\n", (left < e ? left : e) * 0.9 }')"
  if awk -v e="$evidence" 'BEGIN { exit !(e > 0) }'; then
    BOUNDED_GROUP=1 BOUNDED_SUBJECT="row" bounded "$ROW_RUN_EVIDENCE_LIMIT" \
      bash "${ROW_RUN_LOST_PAGE:-$here/../capabilities/ios-simulator/lost_page.sh}" save "$evidence" ||
      echo "::warning::row: what the lost page left could not be saved" >&2
  else
    echo "row: the job has no time past its row for what a lost page left; give it job_timeout_minutes"
  fi
fi
if [ "$status" -eq 124 ] && [ -n "${ROW_HUNG:-}" ]; then
  hung_cmd=("${@:1:$#-1}" "$hung_last")
  echo "::group::row hung $ROW_HUNG"
  BOUNDED_GROUP=1 BOUNDED_SUBJECT="row hung $ROW_HUNG" bounded "$ROW_RUN_HUNG_LIMIT" "${hung_cmd[@]}" || true
  echo "::endgroup::"
fi
# A booted simulator belongs to the system, not to the target's group, and keeps a
# small Mac busy while the steps that report the target run. Only the device the row
# booted is ci's: a kept Mac has its owner's simulators too.
if [ "$status" -eq 124 ] && [ "${GITHUB_ACTIONS:-}" = true ] && command -v xcrun > /dev/null 2>&1; then
  udid="$(bash -c 'unset IOS_SIMULATOR_UDID; . "$1" > /dev/null 2>&1; printf %s "${IOS_SIMULATOR_UDID:-}"' _ "$INPUTS_ENV_FILE")"
  if [ -n "$udid" ]; then
    BOUNDED_SUBJECT="row" bounded "$ROW_RUN_SHUTDOWN_LIMIT" xcrun simctl shutdown "$udid" ||
      echo "::warning::row: the simulator $udid could not be shut down" >&2
  fi
fi
exit "$status"
