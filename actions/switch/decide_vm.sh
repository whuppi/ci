#!/usr/bin/env bash
# Decides whether the virtual machine's job of a pair runs its row, leaves it to
# the hosted machine, or looks again a little later.
#
# Env:
#   JOBS_FILE     a file with the jobs of the run's attempt, a JSON array of the
#                 API's job objects; missing, empty or no such array is a doubt
#   PARTNER       the hosted row's name; its job is named so, or `<caller> / <name>`
#   NOW           the clock in seconds since the epoch
#   RUN_ATTEMPT   the run's attempt
#   FORK          true for a pull request from a fork
#   REQUIRED      true for the job that always runs the row (`machine: vm-required`)
#   WAIT_SECONDS  how long the hosted job may wait for its machine, counted from
#                 the job's creation (default 120)
#
# Prints one word, a tab and the reason:
#   skip   a fork's pull request holds no key for the image, so the hosted
#          machine alone runs the row
#   always this job runs the row whatever the hosted job does, and claims
#          nothing, so the hosted job runs it too when it gets a machine
#   run    this job claims the row and runs it: a later attempt (the hosted job
#          of the first was lost), a hosted job still without a machine after the
#          wait, one that ended without success, and every doubt
#   leave  the hosted job has its machine, or has passed
#   wait   the hosted job has no machine yet and its wait is not over
# Usage: decide_vm.sh
set -euo pipefail

say() { printf '%s\t%s\n' "$1" "$2"; }

if [ "${FORK:-false}" = true ]; then
  say skip "a pull request from a fork holds no key for the image; the hosted machine alone runs the row"
  exit 0  # passes: the decision is printed
fi
if [ "${REQUIRED:-false}" = true ]; then
  say always "the virtual machine's job is required for this row; the hosted job runs it too when it gets a machine"
  exit 0  # passes: the decision is printed
fi
attempt="${RUN_ATTEMPT:-1}"
case "$attempt" in
  "" | *[!0-9]*) say run "the run's attempt '$attempt' is no number, and a doubt means the row runs here"; exit 0 ;;  # passes: the decision is printed
esac
if [ "$attempt" -gt 1 ]; then
  say run "attempt $attempt: a re-run claims the row at once"
  exit 0  # passes: the decision is printed
fi
partner="${PARTNER:-}"
wait_seconds="${WAIT_SECONDS:-120}"
now="${NOW:-}"
case "$now" in
  "" | *[!0-9]*) say run "the clock '$now' is no number, and a doubt means the row runs here"; exit 0 ;;  # passes: the decision is printed
esac
if [ -z "$partner" ] || [ ! -s "${JOBS_FILE:-}" ] || ! jq -e 'type == "array"' "$JOBS_FILE" > /dev/null 2>&1; then
  say run "the jobs of the run could not be read, and a doubt means the row runs here"
  exit 0  # passes: the decision is printed
fi

# count, status, conclusion and creation time of the hosted job.
found="$(jq -r --arg n "$partner" '
  [ .[] | select(type == "object") | select((.name // "") as $j | $j == $n or ($j | endswith(" / " + $n))) ]
  | [ (length | tostring), (.[0].status // ""), (.[0].conclusion // ""),
      ((.[0].created_at // "") | (try fromdateiso8601 catch "") | tostring) ] | join("|")' "$JOBS_FILE" 2>/dev/null)" || found=""
# A bar between the fields: read joins two tabs, and the conclusion may be empty.
IFS='|' read -r count status conclusion created <<< "$found" || true
if [ "${count:-}" != 1 ]; then
  say run "the run has ${count:-no readable} jobs named for the hosted row, not one, and a doubt means the row runs here"
  exit 0  # passes: the decision is printed
fi
case "$status" in
  in_progress) say leave "the hosted job has its machine" ;;
  completed)
    if [ "$conclusion" = success ]; then
      say leave "the hosted job has passed"
    else
      say run "the hosted job ended ${conclusion:-with no conclusion}"
    fi
    ;;
  *)
    case "$created" in
      "" | *[!0-9]*) say run "the hosted job is $status and its creation time could not be read, and a doubt means the row runs here" ;;
      *)
        waited=$((now - created))
        if [ "$waited" -ge "$wait_seconds" ]; then
          say run "the hosted job has had no machine for $waited seconds"
        else
          say wait "the hosted job has had no machine for $waited of $wait_seconds seconds"
        fi
        ;;
    esac
    ;;
esac
