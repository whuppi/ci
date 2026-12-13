#!/usr/bin/env bash
# The auto-retry decision of one finished workflow run, for retry.yml.
#
#   bash tool/ci/retry_run.sh <owner/repo> <run-id>
#
# A hosted job can be cancelled before its first step when GitHub never
# acquires a machine for it ("The job was not acquired by Runner of type
# hosted even after multiple attempts"; the macOS arm64 shortage since 2
# November 2026, actions/runner-images#15291), on any runner. GitHub's own
# advice is to re-run such a job. This reads the run and its jobs from the
# Actions API and acts:
#
#   - a run whose conclusion is not failure is left alone: a run a person
#     cancelled, or one superseded by a newer push, ends cancelled as a whole,
#     and its queued jobs are cancelled with it. Such a job looks exactly like
#     a not-acquired one by shape (no runner, no steps), so the run's own
#     conclusion is the guard, and the annotations are the second.
#   - attempt 1: gh run rerun --failed re-runs the failed jobs, including
#     dependencies — once, as before. The re-run of a failed run includes jobs
#     cancelled before acquisition (seen on this repository's own run
#     48999569542, whose two cancelled macOS jobs ran and passed on attempt 2).
#   - attempts 2..RETRY_MAX_ATTEMPTS: only jobs that ended cancelled with no
#     runner and no steps, and whose annotations say neither that a person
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
# The gh command is $GH (default gh), and RETRY_MAX_ATTEMPTS the bound
# (default 4: the first attempt plus three re-runs), so the offline test runs.
set -euo pipefail

repo="${1:?usage: retry_run.sh <owner/repo> <run-id>}"
run="${2:?}"
printf '%s' "$repo" | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' >/dev/null || { echo "retry_run: bad repo '$repo'" >&2; exit 2; }
printf '%s' "$run" | grep -E '^[0-9]+$' >/dev/null || { echo "retry_run: bad run id '$run'" >&2; exit 2; }
GH="${GH:-gh}"
RETRY_MAX_ATTEMPTS="${RETRY_MAX_ATTEMPTS:-4}"
printf '%s' "$RETRY_MAX_ATTEMPTS" | grep -E '^[0-9]+$' >/dev/null || { echo "retry_run: bad RETRY_MAX_ATTEMPTS '$RETRY_MAX_ATTEMPTS'" >&2; exit 2; }

state=$($GH api "repos/$repo/actions/runs/$run" --jq '[(.conclusion // ""), (.run_attempt // 1 | tostring)] | @tsv')
conclusion="${state%%$'\t'*}"
attempt="${state#*$'\t'}"
if [ "$conclusion" != "failure" ]; then
  echo "retry_run: run $run ended '$conclusion'; a cancelled or green run is never re-run"
  exit 0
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
    $GH run rerun "$run" --repo "$repo" --failed
  else
    echo "retry_run: run $run is red with no failed and no dropped job; nothing to re-run"
  fi
elif [ "$attempt" -lt "$RETRY_MAX_ATTEMPTS" ]; then
  if [ -n "$dropped" ]; then
    for id in $dropped; do
      echo "retry_run: run $run attempt $attempt: re-running job $id, which never got a machine."
      $GH run rerun "$run" --repo "$repo" --job "$id" \
        || echo "retry_run: job $id was not queued for a re-run; the next attempt's event will see it" >&2
    done
  else
    echo "retry_run: run $run attempt $attempt: no job was left without a machine; a real failure keeps the run red"
  fi
else
  echo "retry_run: run $run has used its $RETRY_MAX_ATTEMPTS attempts; leaving it red"
fi
