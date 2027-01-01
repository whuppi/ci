#!/usr/bin/env bash
# Judges each row that two jobs of the run could run: one of them ran it green,
# and none ran it red.
#
# The hosted job of such a pair is given continue-on-error, so the result of
# its rows job says nothing about it; the jobs of the run say which job's row
# step ran (tool/ci/row_pairs.sh). A row that ran on neither fails the gate: a
# green that ran nothing proves nothing. So does a pair the plan table names
# that the run does not hold, and a list of jobs that cannot be read.
#
# A pair whose hosted job is named with ` [hosted]` requires the virtual
# machine's job: the hosted job alone does not pass it. The one exception is a
# pull request from a fork, which holds no key for the image, so the virtual
# machine's job leaves the row there and the hosted job is the one required.
#
# Env:
#   REPOSITORY, RUN_ID, RUN_ATTEMPT  the run, read with the gh command ($GH, default gh)
#   JOBS_FILE  a file with the jobs instead of the API's answer, for the offline test
#   ROW_STEP   how the name of the row step begins (default `Run the row`)
#   EVENT, HEAD_REPO  a pull request whose head is another repository than
#              REPOSITORY is a fork's
#   NEEDS      the needs context of the gate, toJSON(needs)
#   JOBS       the plan's jobs output, a JSON array of text; empty with no plan
#   TABLE      the plan table; each job's `pairs` names the rows it runs as pairs
#   SUMMARY    a file that gets one line for each row (the job's summary)
# With JOBS, every pair of a table job that the plan lists and that succeeded
# must be in the run. Each failing row is named on stderr; the exit status is 1
# when any fails.
# Usage: judge_pairs.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
gh_command="${GH:-gh}"
status=0
fail_row() {
  printf 'row %s %s\n' "$1" "$2" >&2
  status=1
}
note() {
  echo "$1"
  if [ -n "${SUMMARY:-}" ]; then printf -- '- %s\n' "$1" >> "$SUMMARY"; fi
}

fork=false
if [ "${EVENT:-}" = pull_request ] && [ "${HEAD_REPO:-}" != "${REPOSITORY:-}" ]; then fork=true; fi

jobs="${JOBS_FILE:-}"
if [ -z "$jobs" ]; then
  jobs="$(mktemp)"
  trap 'rm -f "$jobs"' EXIT
  $gh_command api "repos/${REPOSITORY:-}/actions/runs/${RUN_ID:-}/attempts/${RUN_ATTEMPT:-1}/jobs?per_page=100" --paginate --jq '.jobs[]' \
    | jq -s '.' > "$jobs" \
    || { echo "gate: the jobs of the run could not be read, so no row of two machines is judged green" >&2; exit 1; }
fi
verdicts="$(JOBS_FILE="$jobs" bash "$here/../../tool/ci/row_pairs.sh")" \
  || { echo "gate: the jobs of the run are not a list of jobs" >&2; exit 1; }

while IFS=$'\t' read -r verdict row hosted vm; do
  [ -n "$verdict" ] || continue
  case "$verdict" in
    hosted) note "row $row ran on the hosted machine" ;;
    vm) note "row $row ran in the virtual machine" ;;
    both) note "row $row ran on the hosted machine and in the virtual machine" ;;
    hosted-alone)
      if [ "$fork" = true ]; then
        note "row $row ran on the hosted machine alone: a pull request from a fork holds no key for the virtual machine's image"
      else
        fail_row "$row" "ran on the hosted machine alone, and its virtual machine's job is required (virtual machine's jobs $vm)"
      fi
      ;;
    none) fail_row "$row" "ran on neither machine (hosted jobs $hosted, virtual machine's jobs $vm); re-run the virtual machine's job, which claims the row at once" ;;
    *) fail_row "$row" "has a row step that did not end in success (hosted jobs $hosted, virtual machine's jobs $vm)" ;;
  esac
done <<< "$verdicts"

if [ -n "${JOBS:-}" ] && [ -f "${TABLE:-}" ]; then
  while IFS= read -r expected; do
    [ -n "$expected" ] || continue
    seen="$(awk -F'\t' -v n="$expected" '$2 == n || substr($2, length($2) - length(n) - 2) == " / " n { print 1; exit }' <<< "$verdicts")"
    [ -n "$seen" ] || fail_row "$expected" "is a row of two machines in the plan table, and the run holds no pair of jobs for it"
  done < <(jq -r --argjson listed "$JOBS" --argjson needs "${NEEDS:-{\}}" '
    .jobs[] | select(.id as $id | ($listed | index($id)) != null and ($needs[$id].result // "") == "success")
    | (.pairs // [])[]' "$TABLE")
fi

exit "$status"
