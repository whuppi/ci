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
#   - a pull request's run is re-run only while its commit is the head of a pull
#     request. The new attempt of a replaced run joins the pull request's
#     concurrency group and cancels the jobs of the newer commit.
#   - a job cancelled at its timeout-minutes (its annotations name the limit)
#     is a failed job everywhere below, and a run that ended cancelled because
#     of one is retried like a failed run.
#   - attempt 1: gh run rerun --failed re-runs the failed jobs, including
#     dependencies — once, as before. The re-run of a failed run includes jobs
#     cancelled before acquisition (seen on this repository's own run
#     48999569542, whose two cancelled jobs ran and passed on attempt 2).
#   - attempts 2..RETRY_MAX_ATTEMPTS: only jobs that ended cancelled with no
#     runner and no steps, and whose annotations say neither that a person
#     cancelled them nor that a higher-priority waiting request did, are
#     re-run one by one by their job id. A real failure of a later attempt is
#     never re-run again, so a genuine break stays red.
#   - a row that two jobs of the run could run (tool/ci/row_pairs.sh pairs
#     them, as the gate does) is read by what the gate reads, never by its
#     jobs' own results. A first job of such a pair that never got a machine
#     is not a dropped job while the row ran green in the other: nothing is
#     missing. A row that ran in neither is re-run by its second job, the
#     one that needs no scarce machine and claims the row at once on a
#     later attempt.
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

# The rows of two jobs, as the gate judges them. A list of jobs that cannot be
# read changes nothing here: the dropped jobs stay as the shape alone says.
all_jobs="$(mktemp)"
trap 'rm -f "$github_error" "$all_jobs"' EXIT
lost=""  # second-job ids of the rows that ran in neither job
if $GH api "repos/$repo/actions/runs/$run/jobs?per_page=100" --paginate --jq '.jobs[]' | jq -s '.' > "$all_jobs" \
  && verdicts=$(JOBS_FILE="$all_jobs" bash "${BASH_SOURCE[0]%/*}/row_pairs.sh"); then
  while IFS=$'\t' read -r verdict _ first second; do
    case "$verdict" in
      none)
        for id in ${second//,/ }; do
          printf '%s' "$id" | grep -E '^[0-9]+$' >/dev/null || continue
          lost="$lost $id"
        done
        ;;
    esac
    # the first job of a pair is never re-run as a dropped job: the second
    # ran the row, or is re-run for it
    for id in ${first//,/ }; do
      kept=""
      for d in $dropped; do
        [ "$d" = "$id" ] || kept="$kept $d"
      done
      dropped="$kept"
    done
  done <<<"$verdicts"
else
  echo "retry_run: the rows of two jobs could not be read; the dropped jobs are re-run by their shape alone" >&2
fi
dropped="$dropped$lost"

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
