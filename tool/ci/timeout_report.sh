#!/usr/bin/env bash
# The time report: for each job of a workflow's recent successful runs, the
# timeout-minutes the job states, its slowest successful run, and the ratio of
# the limit to that run. It flags nothing and never fails a run.
#
#   bash tool/ci/timeout_report.sh <owner/repo> <workflow>...
#
# The sample is the newest page of a workflow's successful runs (the API's
# largest page, 100). The first line of each workflow's section says what it
# read. A job's limit is read from its workflow file at the head SHA of the
# job's slowest run: a number, or for an expression over the matrix the
# job_timeout_minutes (else timeout_minutes) of the row named as the job, and the expression as written
# when no row matches. Without yq there is no limit and no ratio.
#
# Names and values come from the API and the workflow file, so they are data:
# cut to 100 characters, kept to safe characters, and printed in code spans.
# The gh and yq commands are $GH and $YQ (default gh and yq), so the offline
# test runs.
set -uo pipefail

repo="${1:?usage: timeout_report.sh <owner/repo> <workflow>...}"
shift
[ "$#" -gt 0 ] || { echo "timeout_report: name at least one workflow" >&2; exit 2; }
printf '%s' "$repo" | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' >/dev/null || { echo "timeout_report: bad repo '$repo'" >&2; exit 2; }
GH="${GH:-gh}"
YQ="${YQ:-yq}"
have_yq=""
command -v "$YQ" >/dev/null 2>&1 && have_yq=1

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The limit lines of a workflow file, one TSV line each: kind, job name, value.
# row is a row (its name and timeout), lit a job whose timeout is a
# number, expr a job with a literal name whose timeout is an expression. Each
# query is one pipeline: yq does not keep every output of a comma-joined pair.
YQ_ROWS='.jobs | to_entries[] | .value as $j |
  (($j["timeout-minutes"] // "") | tostring) as $t |
  select($t | contains("${{")) |
  (($j.strategy.matrix | select(type == "!!map") | .include) // [])[] |
  ["row", ((.name // "") | tostring), ((.job_timeout_minutes // .timeout_minutes // "") | tostring)] | @tsv'
YQ_EXPR='.jobs | to_entries[] | .key as $k | .value as $j |
  (($j["timeout-minutes"] // "") | tostring) as $t |
  (($j.name // $k) | tostring) as $n |
  select($t | contains("${{")) | select($n | contains("${{") | not) |
  ["expr", $n, $t] | @tsv'
YQ_LIT='.jobs | to_entries[] | .key as $k | .value as $j |
  (($j["timeout-minutes"] // "") | tostring) as $t |
  (($j.name // $k) | tostring) as $n |
  select($t | contains("${{") | not) | ["lit", $n, $t] | @tsv'

clean() { printf '%s' "$1" | tr -cd 'A-Za-z0-9 _.,:()[]/+-' | cut -c1-100; }

# The limit a job states at one head SHA, from the workflow file at that SHA.
limit_of() { # sha path job
  local sha="$1" path="$2" job="$3" map
  map="$tmp/map-$sha-$(printf '%s' "$path" | cksum | cut -d' ' -f1)"
  if [ ! -e "$map" ]; then
    : > "$map"
    if printf '%s' "$path" | grep -E '^\.github/workflows/[A-Za-z0-9._-]+\.ya?ml$' >/dev/null; then
      $GH api "repos/$repo/contents/$path?ref=$sha" --jq .content 2>/dev/null | base64 -d > "$tmp/wf.yml" 2>/dev/null &&
        for q in "$YQ_ROWS" "$YQ_EXPR" "$YQ_LIT"; do $YQ -r "$q" "$tmp/wf.yml" 2>/dev/null; done > "$map"
      rm -f "$tmp/wf.yml"
    fi
  fi
  awk -F'\t' -v job="$job" '
    $2 != job { next }
    $1 == "row" { row = $3 }
    $1 == "lit" { lit = $3 }
    $1 == "expr" { expr = $3 }
    END {
      if (row != "") print row
      else if (lit != "") print lit
      else if (expr != "") print expr
      else print "unknown"
    }' "$map"
}

report_workflow() {
  local wf="$1" name_c id runs_json count from to rows jobs table job secs run created sha path n lim ratio key
  name_c=$(clean "$wf")
  id=$($GH api "repos/$repo/actions/workflows" --paginate --jq ".workflows[] | select(.name == \"$name_c\") | .id" 2>/dev/null | sed -n 1p)
  case "$id" in
    ''|*[!0-9]*) printf '`%s`: no workflow of that name\n\n' "$name_c"; return ;;  # passes: this report judges nothing, it says what it could not read
  esac
  runs_json=$($GH api "repos/$repo/actions/workflows/$id/runs?status=success&per_page=100" 2>/dev/null) || runs_json=""
  printf '%s' "$runs_json" | jq -e '.workflow_runs' >/dev/null 2>&1 || { printf '`%s`: could not read its runs\n\n' "$name_c"; return; }  # passes: this report judges nothing, it says what it could not read
  count=$(printf '%s' "$runs_json" | jq '.workflow_runs | length')
  [ "$count" -gt 0 ] || { printf '`%s`: no successful runs\n\n' "$name_c"; return; }  # passes: this report judges nothing, it says what it found
  from=$(printf '%s' "$runs_json" | jq -r '[.workflow_runs[].created_at] | min | .[:10]')
  to=$(printf '%s' "$runs_json" | jq -r '[.workflow_runs[].created_at] | max | .[:10]')
  printf '`%s`: slowest of %s successful runs, %s to %s\n\n' "$name_c" "$count" "$from" "$to"

  # rows: job, seconds, run, created, head SHA, workflow path, one per successful job
  rows="$tmp/rows-$id"
  : > "$rows"
  printf '%s' "$runs_json" | jq -r '.workflow_runs[] | "\(.id)\t\(.created_at)\t\(.head_sha)\t\(.path)"' |
    while IFS=$'\t' read -r run created sha path; do
      printf '%s' "$run" | grep -E '^[0-9]+$' >/dev/null || continue
      printf '%s' "$sha" | grep -E '^[0-9a-f]{40}$' >/dev/null || continue
      $GH api "repos/$repo/actions/runs/$run/jobs?per_page=100&filter=latest" \
        --jq '.jobs[] | select(.conclusion == "success" and .started_at != null and .completed_at != null) | "\(.name)\t\((.completed_at | fromdateiso8601) - (.started_at | fromdateiso8601))"' 2>/dev/null |
        while IFS=$'\t' read -r job secs; do
          job=$(printf '%s' "$job" | tr -d '\r\n')
          printf '%s' "$secs" | grep -E '^[0-9]+$' >/dev/null || continue
          printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$job" "$secs" "$run" "$created" "$sha" "$path" >> "$rows"
        done
    done
  if [ ! -s "$rows" ]; then
    printf 'no successful job in those runs\n\n'
    return  # passes: this report judges nothing, it says what it found
  fi

  # the slowest run of each job, and how many runs the job passed in
  jobs="$tmp/jobs-$id"
  awk -F'\t' '
    { n[$1]++; if (!($1 in best) || $2 + 0 > best[$1] + 0) { best[$1] = $2; brun[$1] = $3; bcreated[$1] = $4; bsha[$1] = $5; bpath[$1] = $6 } }
    END { for (j in n) printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", j, best[j], brun[j], bcreated[j], bsha[j], bpath[j], n[j] }' "$rows" > "$jobs"

  table="$tmp/table-$id"
  : > "$table"
  while IFS=$'\t' read -r job secs run created sha path n; do
    lim=""; ratio=""; key=999999999
    if [ -n "$have_yq" ]; then
      lim=$(limit_of "$sha" "$path" "$job" | tr -d '`|\r\n' | cut -c1-100)
      [ -n "$lim" ] || lim=unknown
      if printf '%s' "$lim" | grep -E '^[0-9]+$' >/dev/null && [ "$secs" -gt 0 ]; then
        ratio=$(awk -v l="$lim" -v s="$secs" 'BEGIN { printf "%.2f", l * 60 / s }')
        key="$ratio"
      fi
      printf '%s\t| `%s` | %s | [%s s](https://github.com/%s/actions/runs/%s) | %s | %s | %s |\n' \
        "$key" "$(clean "$job")" "$lim" "$secs" "$repo" "$run" "$ratio" "${created%%T*}" "$n" >> "$table"
    else
      printf '%s\t| `%s` | [%s s](https://github.com/%s/actions/runs/%s) | %s | %s |\n' \
        "$key" "$(clean "$job")" "$secs" "$repo" "$run" "${created%%T*}" "$n" >> "$table"
    fi
  done < "$jobs"

  if [ -n "$have_yq" ]; then
    echo '| job | limit (min) | slowest run | ratio, limit / slowest | date of slowest | runs it passed in |'
    echo '|---|---:|---:|---:|---|---:|'
  else
    echo '| job | slowest run | date of slowest | runs it passed in |'
    echo '|---|---:|---|---:|'
  fi
  sort -t$'\t' -k1,1g "$table" | cut -f2-
  printf '\n'
}

main() {
  local wf
  for wf in "$@"; do report_workflow "$wf"; done
  if [ -z "$have_yq" ]; then
    printf 'no `%s` on this runner: the report has no limit column and no ratio\n' "$YQ"
  fi
}

main "$@" > "$tmp/report.md"
cat "$tmp/report.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$tmp/report.md" >> "$GITHUB_STEP_SUMMARY"; fi
exit 0  # passes: this report judges nothing, a job over its limit is not a failure
