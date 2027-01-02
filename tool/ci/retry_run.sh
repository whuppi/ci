#!/usr/bin/env bash
# The auto-retry decision of one finished workflow run, for retry.yml.
#
#   bash tool/ci/retry_run.sh <owner/repo> <run-id>
#
# A hosted job can be cancelled before its first step when GitHub never
# acquires a machine for it ("The job was not acquired by Runner of type
# hosted even after multiple attempts", a shortage of a hosted runner class),
# on any runner. GitHub's own advice is to re-run such a job. This reads the
# run and its jobs from the Actions API and acts:
#
#   - a run whose conclusion is not failure is left alone: a run a person
#     cancelled, or one superseded by a newer push, ends cancelled as a whole,
#     and its queued jobs are cancelled with it. Such a job looks exactly like
#     a not-acquired one by shape (no runner, no steps), so the run's own
#     conclusion is the guard, and the annotations are the second.
#   - a run is re-run only while it is the newest of its workflow on its ref,
#     whatever started it: a push, the schedule, a person or a pull request. The
#     new attempt of an older run joins the ref's concurrency group and cancels
#     every job of the newer one. A pull request's runs are on the pull request's
#     ref and the others on the branch's, so the two are counted apart, and so
#     are the branches of the same name in two forks.
#   - a pull request's run is re-run only while its commit is the head of a pull
#     request, since a closed or moved pull request has no newer run to show it.
#   - a job cancelled at its timeout-minutes (its annotations name the limit)
#     is a failed job everywhere below, and a run that ended cancelled because
#     of one is retried like a failed run.
#   - attempt 1: gh run rerun --failed re-runs the failed jobs, including
#     dependencies — once, as before. The re-run of a failed run includes jobs
#     cancelled before acquisition (seen on this repository's own run
#     48999569542, whose two cancelled jobs ran and passed on attempt 2).
#   - attempts 2..RETRY_MAX_ATTEMPTS: a draw that found no runner the row asks for
#     (its annotation says so) is re-run too, since only another draw can end it; and
#     jobs that ended cancelled with no runner and no steps, and whose annotations say neither that a person
#     cancelled them nor that a higher-priority waiting request did, are
#     re-run one by one by their job id. A real failure of a later attempt is
#     never re-run again, so a genuine break stays red.
#   - past RETRY_MAX_ATTEMPTS: nothing. The shortage can outlast any number;
#     a red run past the bound is a person's call.
#
# Job and step names are data from a run's own workflow file and are never
# used in a command; only numeric ids are, and each is verified first. A
# per-job re-run of a run that is already re-running answers an error: the
# line is printed and the rest are tried, and the next attempt's event sees
# what the error left.
#
# GitHub answers some calls with a server error (a 5xx) for a while. Such a call
# is made again until RETRY_GITHUB_LIMIT seconds have passed since the script
# began, all calls together; any other failure is final at once. GitHub can take a
# re-run and still answer 5xx, so the run's attempt is read before a second ask.
#
# The gh command is $GH (default gh), and RETRY_MAX_ATTEMPTS the bound
# (default 4: the first attempt plus three re-runs), so the offline test runs.
: "${RETRY_GITHUB_LIMIT:=180}"   # seconds in which a call answered 5xx is made again; retry.yml gives the job five minutes
: "${RETRY_GITHUB_PAUSE:=5}"     # seconds before such a call is made again
set -euo pipefail

repo="${1:?usage: retry_run.sh <owner/repo> <run-id>}"
run="${2:?}"
printf '%s' "$repo" | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' >/dev/null || { echo "retry_run: bad repo '$repo'" >&2; exit 2; }
printf '%s' "$run" | grep -E '^[0-9]+$' >/dev/null || { echo "retry_run: bad run id '$run'" >&2; exit 2; }
# shellcheck source=wait_lib.sh
source "${BASH_SOURCE[0]%/*}/wait_lib.sh"
# shellcheck source=job_timeout_lib.sh
source "${BASH_SOURCE[0]%/*}/job_timeout_lib.sh"

gh_command="${GH:-gh}"
github_error="$(mktemp)"
trap 'rm -f "$github_error"' EXIT
github_end="$(clock_at "$RETRY_GITHUB_LIMIT")"

# server_error: whether the last refused call was answered with a 5xx and there is
# time to make it again. Waits the pause then.
server_error() {
  grep -E 'HTTP 5[0-9][0-9]' "$github_error" >/dev/null || return 1
  if clock_past "$(clock_at)" "$github_end"; then return 1; fi
  echo "retry_run: GitHub answered with a server error, asking again: $(sed -n 1p "$github_error")" >&2
  sleep "$RETRY_GITHUB_PAUSE"
}

# ask_github <arguments of gh...>: what the call printed. An answer that broke off
# is never mixed with the next one.
ask_github() {
  local out status
  while :; do
    status=0
    out=$($gh_command "$@" 2>"$github_error") || status=$?
    if [ "$status" = 0 ]; then
      [ -z "$out" ] || printf '%s\n' "$out"
      return 0  # passes: GitHub answered, and its answer is printed
    fi
    server_error || break
  done
  cat "$github_error" >&2
  return "$status"  # passes: the status of the call that failed
}
# job_timeout_lib.sh and the reads below call $GH.
GH=ask_github

# rerun <what to re-run...>: asks once for a re-run that GitHub takes.
rerun() {
  local status now
  while :; do
    status=0
    $gh_command run rerun "$run" --repo "$repo" "$@" 2>"$github_error" || status=$?
    [ "$status" != 0 ] || return 0  # passes: GitHub took the re-run
    server_error || break
    now=$(ask_github api "repos/$repo/actions/runs/$run" --jq '.run_attempt // 1') || return
    if [ "$now" -gt "$attempt" ]; then
      echo "retry_run: GitHub took the re-run although it answered with a server error: run $run is at attempt $now"
      return 0  # passes: the run has a new attempt, so GitHub took the re-run
    fi
  done
  cat "$github_error" >&2
  return "$status"  # passes: the status of the call that failed
}

RETRY_MAX_ATTEMPTS="${RETRY_MAX_ATTEMPTS:-4}"
printf '%s' "$RETRY_MAX_ATTEMPTS" | grep -E '^[0-9]+$' >/dev/null || { echo "retry_run: bad RETRY_MAX_ATTEMPTS '$RETRY_MAX_ATTEMPTS'" >&2; exit 2; }

state=$($GH api "repos/$repo/actions/runs/$run" --jq '[(.conclusion // ""), (.run_attempt // 1 | tostring)] | @tsv')
conclusion="${state%%$'\t'*}"
attempt="${state#*$'\t'}"
timed=""
if [ "$conclusion" = "cancelled" ]; then
  # a job that ran past its timeout-minutes ends cancelled, so a cancelled run
  # with such a job is a failure to retry; any other cancel is left alone
  ids=$($GH api "repos/$repo/actions/runs/$run/jobs?per_page=100" --paginate \
    --jq '.jobs[] | select(.conclusion == "cancelled") | ((.database_id // .id) | tostring)')
  for id in $ids; do
    if job_timed_out "$id" >/dev/null; then
      timed=1
      break
    fi
  done
fi
if [ "$conclusion" != "failure" ] && [ -z "$timed" ]; then
  echo "retry_run: run $run ended '$conclusion'; a cancelled or green run is never re-run"
  exit 0  # passes: a cancelled or green run is never re-run
fi

# The run's place: its workflow, its number in it, and the ref it is on. A branch is
# read URI-encoded, and a fork that is gone has no name.
place=$($GH api "repos/$repo/actions/runs/$run" \
  --jq '"\(.workflow_id) \(.run_number) \(.head_repository.full_name // "-") \(.event | startswith("pull_request")) \(.head_branch | @uri)"')
read -r workflow number source pull branch <<<"$place"
[[ "$workflow" =~ ^[0-9]+$ && "$number" =~ ^[0-9]+$ && "$source" =~ ^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|-)$ && "$pull" =~ ^(true|false)$ && -n "$branch" ]] ||
  { echo "retry_run: run $run has no readable workflow, number and ref: $place" >&2; exit 1; }
# GitHub lists the runs newest first, so a newer one is on the first page.
newest=$($GH api "repos/$repo/actions/workflows/$workflow/runs?branch=$branch&per_page=100" \
  --jq "[.workflow_runs[] | select((.head_repository.full_name // \"-\") == \"$source\" and (.event | startswith(\"pull_request\")) == $pull) | .run_number] | max // 0")
if [ "$newest" != "$number" ]; then
  echo "retry_run: run $run is number $number of its workflow, and the newest on its ref is $newest; an older run is never re-run, since that would cancel the newer one"
  exit 0  # passes: a run that is not the newest is never re-run
fi

query=$($GH api "repos/$repo/actions/runs/$run" \
  --jq 'if .event == "pull_request" then "state=all&per_page=100&head=" + ((.head_repository.owner.login // "") + ":" + .head_branch | @uri) else "" end')
if [ -n "$query" ]; then
  sha=$($GH api "repos/$repo/actions/runs/$run" --jq '.head_sha')
  heads=$($GH api "repos/$repo/pulls?$query" --jq '.[].head.sha')
  if ! grep -Fx -- "$sha" <<<"$heads" >/dev/null; then
    echo "retry_run: run $run is of commit $sha, which is the head of no pull request any more; a replaced run is never re-run"
    exit 0  # passes: a replaced run is never re-run
  fi
fi

# rows: job id<TAB>conclusion<TAB>never-got-a-runner<TAB>steps-count
rows=$($GH api "repos/$repo/actions/runs/$run/jobs?per_page=100" --paginate \
  --jq '.jobs[] | select(.conclusion == "failure" or .conclusion == "cancelled") | [((.database_id // .id) | tostring), .conclusion, ((.runner_name // "") == "" | tostring), (((.steps // []) | length) | tostring)] | @tsv')

failed=0
dropped=""  # job ids of cancelled jobs a runner never took
while IFS=$'\t' read -r id concl norunner steps; do
  [ -n "$id" ] || continue
  printf '%s' "$id" | grep -E '^[0-9]+$' >/dev/null || continue
  if [ "$concl" = "failure" ]; then
    failed=1
    if [ "$attempt" -gt 1 ]; then
      ann=$($GH api "repos/$repo/check-runs/$id/annotations" --jq '[.[].message // ""] | join(" | ")' 2>/dev/null) || ann=""
      case "$ann" in *" draws found "*) dropped="$dropped $id" ;; esac
    fi
    continue
  fi
  # a job that ran and was cancelled at its limit is a failure, never a dropped job
  if [ "$steps" != "0" ] && job_timed_out "$id" >/dev/null; then
    failed=1
    continue
  fi
  [ "$norunner" = "true" ] && [ "$steps" = "0" ] || continue
  # A person-cancelled or superseded queued job has the same shape; only its
  # annotations tell. A failed annotations read leaves the job dropped: the
  # shape inside a failed run is GitHub's own acquisition failure.
  ann=""
  ann=$($GH api "repos/$repo/check-runs/$id/annotations" --jq '[.[].message // ""] | join(" | ")' 2>/dev/null) \
    || echo "retry_run: job $id annotations unreadable; reading the shape alone" >&2
  annl=$(printf '%s' "$ann" | tr 'A-Z' 'a-z')
  case "$annl" in
    *"was canceled"* | *"was cancelled"* | *"canceling since"*)
      echo "retry_run: job $id was cancelled on purpose; left alone"
      continue
      ;;
  esac
  dropped="$dropped $id"
done <<<"$rows"

if [ "$attempt" -eq 1 ]; then
  if [ "$failed" -eq 1 ] || [ -n "$dropped" ]; then
    echo "retry_run: run $run attempt 1: failed=$failed, jobs left without a machine:${dropped:- none}; re-running the failed jobs."
    rerun --failed
  else
    echo "retry_run: run $run is red with no failed and no dropped job; nothing to re-run"
  fi
elif [ "$attempt" -lt "$RETRY_MAX_ATTEMPTS" ]; then
  if [ -n "$dropped" ]; then
    for id in $dropped; do
      echo "retry_run: run $run attempt $attempt: re-running job $id, which never got a machine."
      rerun --job "$id" \
        || echo "retry_run: job $id was not queued for a re-run; the next attempt's event will see it" >&2
    done
  else
    echo "retry_run: run $run attempt $attempt: no job was left without a machine; a real failure keeps the run red"
  fi
else
  echo "retry_run: run $run has used its $RETRY_MAX_ATTEMPTS attempts; leaving it red"
fi
