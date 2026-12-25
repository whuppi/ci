#!/usr/bin/env bash
# The ledger of failures the auto-retry absorbed.
#
#   bash tool/ci/absorbed_failures.sh <owner/repo> <window-days> <workflow>...
#
# retry.yml re-runs the failed jobs of a run's first attempt, and the jobs of a
# later attempt that never got a machine; a green last attempt hides the ones
# before it. This reads the Actions API instead of the retry: every run of the
# named workflows in the last 30 days with more than one attempt, and in each
# attempt but the last, every job that failed or that GitHub cancelled before it
# had a machine (no runner name and no step: GitHub's capacity, not the job's
# fault, listed as "never got a machine"), and every job cancelled at its
# timeout-minutes, which the annotations name (listed as "timed out at its
# limit"). A person's cancel is no failure. It keeps one open issue labelled
# the absorbed ledger's issue (role absorbed-ledger): a comment per call that lists the failures of the last
# <window-days> days (none when there are none), and a body with the 30-day count
# per job, highest first.
#
# Job and step names come from the run's workflow file, which a fork's pull
# request can set, so they are data only: cut to 100 characters, kept to letters,
# digits, spaces and _.,:()[]/+-, and printed in code spans. Links are built from
# numeric ids. Nothing from the API reaches a shell expansion.
#
# A workflow name that no workflow of the repository has stops the run with exit 1,
# before any issue is touched.
#
# The gh command is $GH (default gh), so the offline test runs.
set -euo pipefail

repo="${1:?usage: absorbed_failures.sh <owner/repo> <window-days> <workflow>...}"
days="${2:?}"
shift 2
[ "$#" -gt 0 ] || { echo "absorbed_failures: name at least one workflow" >&2; exit 2; }
printf '%s' "$repo" | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' >/dev/null || { echo "absorbed_failures: bad repo '$repo'" >&2; exit 2; }
printf '%s' "$days" | grep -E '^[0-9]+$' >/dev/null || { echo "absorbed_failures: bad window '$days'" >&2; exit 2; }
GH="${GH:-gh}"
# shellcheck source=job_timeout_lib.sh
source "${BASH_SOURCE[0]%/*}/job_timeout_lib.sh"
LABEL="$(jq -r '.[] | select(.role == "absorbed-ledger") | .name' "${BASH_SOURCE[0]%/*}/../labels.json")"
TITLE="CI failures the auto-retry absorbed"

since30=$(jq -rn '(now - 30 * 86400) | strftime("%Y-%m-%dT%H:%M:%SZ")')
since_window=$(jq -rn --argjson d "$days" '(now - $d * 86400) | strftime("%Y-%m-%dT%H:%M:%SZ")')

clean() { # untrusted text -> safe code-span content
  printf '%s' "$1" | tr -cd 'A-Za-z0-9 _.,:()[]/+-' | cut -c1-100
}

# rows: created<TAB>run<TAB>job id<TAB>workflow<TAB>job<TAB>step
rows=$(mktemp)
trap 'rm -f "$rows"' EXIT
# id and name of every workflow of the repository, tab-separated, one per line
workflows=$($GH api "repos/$repo/actions/workflows" --paginate --jq '.workflows[] | "\(.id)\t\(.name)"')
known() { awk -F'\t' '{ print $2 }' <<<"$workflows" | while IFS= read -r n; do printf '%s, ' "$(clean "$n")"; done | sed 's/, $//'; }
for workflow in "$@"; do
  name=$(clean "$workflow")
  id=$(awk -F'\t' -v n="$name" '$2 == n { print $1; exit }' <<<"$workflows")
  [ -n "$id" ] || { echo "absorbed_failures: no workflow named '$name' in $repo; its workflows are: $(known)" >&2; exit 1; }
  $GH api "repos/$repo/actions/workflows/$id/runs?created=>=$since30&per_page=100" --paginate \
    --jq '.workflow_runs[] | select(.run_attempt > 1) | "\(.id)\t\(.created_at)\t\(.run_attempt)"' |
    while IFS=$'\t' read -r run created attempts; do
      printf '%s' "$run" | grep -E '^[0-9]+$' >/dev/null || continue
      printf '%s' "$attempts" | grep -E '^[0-9]+$' >/dev/null || continue
      attempt=1
      while [ "$attempt" -lt "$attempts" ]; do
        $GH api "repos/$repo/actions/runs/$run/attempts/$attempt/jobs?per_page=100" --paginate \
          --jq '.jobs[] | if .conclusion == "failure" then "\(.id)\t\(.name)\tfailed\t\(([.steps[]? | select(.conclusion == "failure") | .name] | first) // "")"
            elif .conclusion == "cancelled" and ((.runner_name // "") == "") and (([.steps[]?] | length) == 0) then "\(.id)\t\(.name)\tnever\t"
            elif .conclusion == "cancelled" then "\(.id)\t\(.name)\tcancelled\t"
            else empty end' |
          while IFS=$'\t' read -r job name kind step; do
            printf '%s' "$job" | grep -E '^[0-9]+$' >/dev/null || continue
            case "$kind" in
              never) step="never got a machine" ;;
              cancelled)
                # a cancel on a machine is a failure only when the job ran past its limit
                limit=$(job_timed_out "$job") || continue
                step="timed out at its limit of $limit"
                ;;
            esac
            printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$created" "$run" "$job" "$(clean "$workflow")" "$(clean "$name")" "$(clean "$step")" "$attempt" >> "$rows"
          done
        attempt=$((attempt + 1))
      done
    done
done

window=$(awk -F'\t' -v s="$since_window" '$1 >= s' "$rows" | sort)
body="Failures that an attempt hit and the auto-retry absorbed (a job GitHub never gave a machine says so), from the Actions API (\`tool/ci/absorbed_failures.sh\` in whuppi/ci). A job that appears often is flaky or broken; fix its cause.

**Last 30 days, by job:**
"
if [ -s "$rows" ]; then
  body+=$(awk -F'\t' '{print $4 " / " $5}' "$rows" | sort | uniq -c | sort -rn | awk '{n=$1; $1=""; sub(/^ /, ""); printf "- %d × `%s`\n", n, $0}')
else
  body+="- none"
fi

if [ -n "${DRY_RUN:-}" ]; then
  printf '%s\n\n--- window ---\n%s\n' "$body" "$window"
  exit 0  # passes: a dry run prints and writes nothing
fi

# GitHub creates an unknown label on an issue, grey and undescribed, so the
# label must already be in the repository: the label sync makes it.
$GH label list --repo "$repo" --limit 500 --json name --jq '.[].name' | grep -xF -- "$LABEL" >/dev/null \
  || { echo "absorbed_failures: label $LABEL is not in $repo: run the label sync" >&2; exit 1; }
issue=$($GH issue list --repo "$repo" --label "$LABEL" --state open --json number --jq '.[0].number // empty')
if [ -z "$issue" ]; then
  issue=$($GH issue create --repo "$repo" --title "$TITLE" --label "$LABEL" --body "$body" | sed -n 's#.*/issues/\([0-9][0-9]*\)$#\1#p')
else
  $GH issue edit "$issue" --repo "$repo" --body "$body" >/dev/null
fi
if [ -n "$window" ]; then
  comment="**Absorbed in the last $days days:**
"
  comment+=$(printf '%s\n' "$window" | awk -F'\t' -v r="$repo" '{
    step = ($6 == "") ? "" : (($6 ~ /^timed out at its limit of /) ? ": " $6 : (($6 == "never got a machine") ? ": never got a machine" : " at step `" $6 "`"))
    printf "- %s: `%s / %s`%s ([attempt %s](https://github.com/%s/actions/runs/%s/job/%s))\n", substr($1, 1, 10), $4, $5, step, $7, r, $2, $3 }')
  $GH issue comment "$issue" --repo "$repo" --body "$comment" >/dev/null
fi
echo "absorbed_failures: $(wc -l < "$rows" | tr -d ' ') in 30 days, $(printf '%s' "$window" | grep -c . || true) in the window; issue #$issue"
