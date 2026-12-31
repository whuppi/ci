#!/usr/bin/env bash
# One issue while an unattended CI run is red.
#
#   bash tool/ci/unattended_failures.sh <owner/repo> <branch> <workflow>...
#
# A CI run nobody waits for (a schedule, or a push to the development branch)
# can end red and nobody learns of it: retry.yml re-runs a red first attempt
# once, and a second red attempt is a mark on a page nobody opens. For each named
# workflow this reads the completed runs on <branch> of the last 14 days, keeps
# the schedule and push runs, and takes the newest run of each event as that
# pair's state. It keeps one open issue labelled with the unattended ledger's label (role unattended-ledger): created
# or edited while any pair is red, closed (with a comment) when none is.
#
# A row that two jobs of a run could run (tool/ci/row_pairs.sh) is read as the
# gate reads it: the job that did not get a machine is no failure when the
# other job ran the row green, and is not listed.
#
# A red first attempt updated less than 30 minutes ago may still be re-run by
# the retry, so then the script says so and changes nothing.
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
# DRY_RUN=1 prints the body and changes nothing.
set -euo pipefail

repo="${1:?usage: unattended_failures.sh <owner/repo> <branch> <workflow>...}"
branch="${2:?}"
shift 2
[ "$#" -gt 0 ] || { echo "unattended_failures: name at least one workflow" >&2; exit 2; }
printf '%s' "$repo" | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' >/dev/null || { echo "unattended_failures: bad repo '$repo'" >&2; exit 2; }
printf '%s' "$branch" | grep -E '^[A-Za-z0-9._/-]+$' >/dev/null || { echo "unattended_failures: bad branch '$branch'" >&2; exit 2; }
GH="${GH:-gh}"
# shellcheck source=job_timeout_lib.sh
source "${BASH_SOURCE[0]%/*}/job_timeout_lib.sh"
LABEL="$(jq -r '.[] | select(.role == "unattended-ledger") | .name' "${BASH_SOURCE[0]%/*}/../labels.json")"
TITLE="Unattended CI runs are red"

since=$(jq -rn '(now - 14 * 86400) | strftime("%Y-%m-%dT%H:%M:%SZ")')
fresh=$(jq -rn '(now - 30 * 60) | strftime("%Y-%m-%dT%H:%M:%SZ")')

clean() { # untrusted text -> safe code-span content
  printf '%s' "$1" | tr -cd 'A-Za-z0-9 _.,:()[]/+-' | cut -c1-100
}

is_red() { # conclusion -> status 0 when the run counts as red
  case "$1" in failure | cancelled | timed_out | startup_failure) return 0 ;; esac  # passes: a predicate answers yes
  return 1
}

# pairs: workflow<TAB>event<TAB>run<TAB>created<TAB>updated<TAB>attempt<TAB>conclusion
pairs=$(mktemp)
rows=$(mktemp)
pair_jobs=$(mktemp)
trap 'rm -f "$pairs" "$rows" "$pair_jobs"' EXIT
# id and name of every workflow of the repository, tab-separated, one per line
workflows=$($GH api "repos/$repo/actions/workflows" --paginate --jq '.workflows[] | "\(.id)\t\(.name)"')
known() { awk -F'\t' '{ print $2 }' <<<"$workflows" | while IFS= read -r n; do printf '%s, ' "$(clean "$n")"; done | sed 's/, $//'; }
for workflow in "$@"; do
  name=$(clean "$workflow")
  id=$(awk -F'\t' -v n="$name" '$2 == n { print $1; exit }' <<<"$workflows")
  printf '%s' "$id" | grep -E '^[0-9]+$' >/dev/null || { echo "unattended_failures: no workflow named '$name' in $repo; its workflows are: $(known)" >&2; exit 1; }
  $GH api "repos/$repo/actions/workflows/$id/runs?branch=$branch&status=completed&created=>=$since&per_page=100" --paginate \
    --jq '.workflow_runs[] | select(.event == "schedule" or .event == "push") | [.event, .created_at, .id, .updated_at, .run_attempt, (.conclusion // "")] | @tsv' > "$rows"
  # the newest run of each event is that pair's state
  sort -t $'\t' -k1,1 -k2,2r "$rows" | awk -F'\t' '!seen[$1]++' |
    while IFS=$'\t' read -r event created run updated attempt conclusion; do
      printf '%s' "$run" | grep -E '^[0-9]+$' >/dev/null || continue
      printf '%s' "$attempt" | grep -E '^[0-9]+$' >/dev/null || continue
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$event" "$run" "$created" "$updated" "$attempt" "$conclusion" >> "$pairs"
    done
done

seen=$(grep -c . "$pairs" || true)

# a red first attempt that the retry may still re-run decides nothing yet
while IFS=$'\t' read -r name event run created updated attempt conclusion; do
  if is_red "$conclusion" && [ "$attempt" = 1 ] && [[ "$updated" > "$fresh" ]]; then
    echo "unattended_failures: $name on $event, run $run, ended red under 30 minutes ago and may still be re-run; nothing changed"
    exit 0  # passes: a fresh red run may still be re-run, so nothing is decided
  fi
done < "$pairs"

# body: one heading per red pair, one bullet per job that did not pass
red_ids=""
body="This issue lists the unattended CI runs (a schedule, or a push to \`$branch\`) whose newest run ended red. It closes by itself when the newest unattended run of each workflow is green again (\`tool/ci/unattended_failures.sh\` in whuppi/ci)."
red_list=""
red_count=0
green_list=""
while IFS=$'\t' read -r name event run created updated attempt conclusion; do
  day=$(printf '%s' "$created" | tr -cd '0-9-' | cut -c1-10)
  link="https://github.com/$repo/actions/runs/$run"
  if ! is_red "$conclusion"; then
    green_list+="- $name on $event: [run]($link)"$'\n'
    continue
  fi
  red_count=$((red_count + 1))
  red_ids+="$run"$'\n'
  red_list+="- **$name** on $event, $day, [run]($link)"$'\n'
  body+=$'\n\n'"**$name on $event**, $day, [run]($link)"
  jobs=$($GH api "repos/$repo/actions/runs/$run/jobs?filter=latest&per_page=100" --paginate --jq '
    .jobs[] | select(.conclusion == "failure" or .conclusion == "cancelled")
    | (.steps // []) as $s
    | ([$s[] | select(.conclusion == "failure") | .name] | first // "") as $step
    | [.id,
       (if ((.runner_id // 0) == 0 and ($s | length) == 0) then "norunner"
        elif $step != "" then "step"
        elif .conclusion == "cancelled" then "cancelled"
        else "failed" end),
       .name, $step] | @tsv')
  # ids of the jobs of a pair whose row the other job ran green, between commas
  spared=","
  if $GH api "repos/$repo/actions/runs/$run/jobs?filter=latest&per_page=100" --paginate --jq '.jobs[]' | jq -s '.' > "$pair_jobs" \
    && verdicts=$(JOBS_FILE="$pair_jobs" bash "${BASH_SOURCE[0]%/*}/row_pairs.sh"); then
    while IFS=$'\t' read -r verdict _ first second; do
      case "$verdict" in hosted | vm | both) spared+="$first,$second," ;; esac
    done <<< "$verdicts"
  fi
  while IFS=$'\t' read -r job kind jname step; do
    printf '%s' "$job" | grep -E '^[0-9]+$' >/dev/null || continue
    case "$spared" in *",$job,"*) continue ;; esac
    case "$kind" in
      norunner) class="no runner" ;;
      step) class="failed at step \`$(clean "$step")\`" ;;
      cancelled)
        class="cancelled"
        if limit=$(job_timed_out "$job"); then class="timed out at its limit of $limit"; fi
        ;;
      *) class="failed" ;;
    esac
    body+=$'\n'"- \`$(clean "$jname")\`: $class ([job]($link/job/$job))"
  done <<< "$jobs"
done < "$pairs"
red_marker=$(printf '%s' "$red_ids" | grep -E '^[0-9]+$' | sort -un | paste -sd, - || true)
body+=$'\n\n'"<!-- runs: $red_marker -->"

if [ -n "${DRY_RUN:-}" ]; then
  if [ "$red_count" -gt 0 ]; then printf '%s\n' "$body"; else echo "no red pair"; fi
  echo "unattended_failures: $seen pairs, $red_count red; dry run, no issue touched"
  exit 0  # passes: a dry run touches no issue
fi

issue=$($GH issue list --repo "$repo" --label "$LABEL" --state open --json number --jq '.[0].number // empty')
if [ -n "$issue" ]; then
  printf '%s' "$issue" | grep -E '^[0-9]+$' >/dev/null || { echo "unattended_failures: bad issue number" >&2; exit 1; }
fi

if [ "$red_count" -gt 0 ]; then
  if [ -z "$issue" ]; then
    # GitHub creates an unknown label on an issue, grey and undescribed, so the
    # label must already be in the repository: the label sync makes it.
    $GH label list --repo "$repo" --limit 500 --json name --jq '.[].name' | grep -xF -- "$LABEL" >/dev/null \
      || { echo "unattended_failures: label $LABEL is not in $repo: run the label sync" >&2; exit 1; }
    issue=$($GH issue create --repo "$repo" --title "$TITLE" --label "$LABEL" --body "$body" | sed -n 's#.*/issues/\([0-9][0-9]*\)$#\1#p')
  else
    old=$($GH issue view "$issue" --repo "$repo" --json body --jq .body | sed -n 's/.*<!-- runs: \([0-9,]*\) -->.*/\1/p' | sed -n 1p)
    $GH issue edit "$issue" --repo "$repo" --body "$body" >/dev/null
    if [ "$old" != "$red_marker" ]; then
      $GH issue comment "$issue" --repo "$repo" --body "**Red unattended runs:**
$red_list" >/dev/null
    fi
  fi
elif [ -n "$issue" ]; then
  $GH issue comment "$issue" --repo "$repo" --body "Green again:
$green_list" >/dev/null
  $GH issue close "$issue" --repo "$repo" >/dev/null
fi
if [ -n "$issue" ]; then where="issue #$issue"; else where="no issue"; fi
echo "unattended_failures: $seen pairs, $red_count red; $where"
