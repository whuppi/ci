# shellcheck shell=bash
# A job that passes its timeout-minutes ends cancelled, not timed out: the API
# gives no timed_out conclusion for a job. Its only mark is an annotation, "The
# job has exceeded the maximum execution time of 10m0s". The CI scripts that
# read job conclusions share this check. Sourced, never run; the caller sets
# $GH (the gh command) and $repo (owner/repo) before it calls the function:
#
#   source "${BASH_SOURCE[0]%/*}/job_timeout_lib.sh"      (from a script of tool/ci/)

# The caller's $repo is kept; the default only tells shellcheck, which reads this file alone, that it is set.
: "${repo:=}"

# job_timed_out <job id>: prints the limit (e.g. 10m0s) and returns 0 when the
# job's annotations say it hit its timeout-minutes; returns 1 otherwise, and
# also when the annotations cannot be read.
job_timed_out() {
  local id="$1" ann limit
  printf '%s' "$id" | grep -E '^[0-9]+$' >/dev/null || return 1
  ann=$($GH api "repos/$repo/check-runs/$id/annotations" --jq '[.[].message // ""] | join(" | ")' 2>/dev/null) || return 1
  limit=$(printf '%s' "$ann" | sed -n 's/.*has exceeded the maximum execution time of \([0-9hms.]*\).*/\1/p' | sed -n 1p)
  [ -n "$limit" ] || return 1
  printf '%s\n' "$limit"
}
