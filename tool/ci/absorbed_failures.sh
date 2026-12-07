#!/usr/bin/env bash
# absorbed_failures.sh — the ledger of failures the auto-retry absorbed.
#
#   bash tool/ci/absorbed_failures.sh <owner/repo> <window-days> <workflow>...
#
# retry.yml re-runs the failed jobs of a run's first attempt, and a green second
# attempt hides the first. This reads the Actions API instead of the retry: every
# run of the named workflows in the last 30 days with more than one attempt,
# whose first attempt had failed jobs. It keeps one open issue labelled
# ci-absorbed-failure: a comment per call that lists the failures of the last
# <window-days> days (none when there are none), and a body with the 30-day count
# per job, highest first.
#
# Job and step names come from the run's workflow file, which a fork's pull
# request can set, so they are data only: cut to 100 characters, kept to letters,
# digits, spaces and _.,:()[]/+-, and printed in code spans. Links are built from
# numeric ids. Nothing from the API reaches a shell expansion.
#
# The gh command is $GH (default gh), so the fixture test runs offline.
set -euo pipefail

repo="${1:?usage: absorbed_failures.sh <owner/repo> <window-days> <workflow>...}"
days="${2:?}"
shift 2
[ "$#" -gt 0 ] || { echo "absorbed_failures: name at least one workflow" >&2; exit 2; }
printf '%s' "$repo" | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' >/dev/null || { echo "absorbed_failures: bad repo '$repo'" >&2; exit 2; }
printf '%s' "$days" | grep -E '^[0-9]+$' >/dev/null || { echo "absorbed_failures: bad window '$days'" >&2; exit 2; }
GH="${GH:-gh}"
LABEL=ci-absorbed-failure
TITLE="CI failures the auto-retry absorbed"

since30=$(jq -rn '(now - 30 * 86400) | strftime("%Y-%m-%dT%H:%M:%SZ")')
since_window=$(jq -rn --argjson d "$days" '(now - $d * 86400) | strftime("%Y-%m-%dT%H:%M:%SZ")')

clean() { # untrusted text -> safe code-span content
  printf '%s' "$1" | tr -cd 'A-Za-z0-9 _.,:()[]/+-' | cut -c1-100
}

# rows: created<TAB>run<TAB>job id<TAB>workflow<TAB>job<TAB>step
rows=$(mktemp)
trap 'rm -f "$rows"' EXIT
for workflow in "$@"; do
  id=$($GH api "repos/$repo/actions/workflows" --paginate --jq ".workflows[] | select(.name == \"$(clean "$workflow")\") | .id" | sed -n 1p)
  [ -n "$id" ] || { echo "absorbed_failures: no workflow named '$(clean "$workflow")'" >&2; continue; }
  $GH api "repos/$repo/actions/workflows/$id/runs?created=>=$since30&per_page=100" --paginate \
    --jq '.workflow_runs[] | select(.run_attempt > 1) | "\(.id)\t\(.created_at)"' |
    while IFS=$'\t' read -r run created; do
      printf '%s' "$run" | grep -E '^[0-9]+$' >/dev/null || continue
      $GH api "repos/$repo/actions/runs/$run/attempts/1/jobs?per_page=100" --paginate \
        --jq '.jobs[] | select(.conclusion == "failure") | "\(.id)\t\(.name)\t\(([.steps[]? | select(.conclusion == "failure") | .name] | first) // "")"' |
        while IFS=$'\t' read -r job name step; do
          printf '%s' "$job" | grep -E '^[0-9]+$' >/dev/null || continue
          printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$created" "$run" "$job" "$(clean "$workflow")" "$(clean "$name")" "$(clean "$step")" >> "$rows"
        done
    done
done

window=$(awk -F'\t' -v s="$since_window" '$1 >= s' "$rows" | sort)
body="Failures that a first attempt hit and the auto-retry absorbed, from the Actions API (\`tool/ci/absorbed_failures.sh\` in whuppi/ci). A job that appears often is flaky or broken; fix its cause.

**Last 30 days, by job:**
"
if [ -s "$rows" ]; then
  body+=$(awk -F'\t' '{print $4 " / " $5}' "$rows" | sort | uniq -c | sort -rn | awk '{n=$1; $1=""; sub(/^ /, ""); printf "- %d × `%s`\n", n, $0}')
else
  body+="- none"
fi

if [ -n "${DRY_RUN:-}" ]; then
  printf '%s\n\n--- window ---\n%s\n' "$body" "$window"
  exit 0
fi

$GH label create "$LABEL" --repo "$repo" --description "A CI failure the auto-retry absorbed" --color d93f0b >/dev/null 2>&1 || true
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
    step = ($6 == "") ? "" : " at step `" $6 "`"
    printf "- %s: `%s / %s`%s ([attempt 1](https://github.com/%s/actions/runs/%s/job/%s))\n", substr($1, 1, 10), $4, $5, step, r, $2, $3 }')
  $GH issue comment "$issue" --repo "$repo" --body "$comment" >/dev/null
fi
echo "absorbed_failures: $(wc -l < "$rows" | tr -d ' ') in 30 days, $(printf '%s' "$window" | grep -c . || true) in the window; issue #$issue"
