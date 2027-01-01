#!/usr/bin/env bash
# Proves the gate's verdict on a row of two machines offline: a row one job or
# both ran green passes, and the gate says which machine ran it; a row that ran
# on neither fails, and so does one with a red row step, a pair of the plan
# table that the run does not hold, and a list of jobs that cannot be read. A
# pair whose virtual machine's job is required passes by that job, and by the
# hosted job alone only on a pull request from a fork.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
gate="$here/judge_pairs.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

row="app: Test (mac-arm64)"
# pair <hosted row step> <vm row step>: the two jobs of the row, each with the
# conclusion of its row step; `absent` is a job with no steps, `gone` no job,
# `running` a step that has not ended.
pair() {
  jq -n --arg row "$row" --arg h "$1" --arg v "$2" '
    def job($id; $name; $c):
      if $c == "gone" then empty
      else {id: $id, name: $name, steps: (
        if $c == "absent" then []
        else [ {name: "Set up job", conclusion: "success"},
               {name: "Run the row with this checkout", conclusion: (if $c == "running" then null else $c end)} ] end)}
      end;
    [ job(1; $row; $h), job(2; $row + " [VM]"; $v), job(3; "app: Test (x64)"; "failure") ]' > "$dir/jobs.json"
}
echo '{"message":"x"}' > "$dir/error.json"

cat > "$dir/table.json" <<TABLE
{"jobs": [{"id": "rows-base", "class": "base", "pairs": ["$row"]}]}
TABLE
judge() { JOBS_FILE="$dir/jobs.json" SUMMARY="$dir/summary" bash "$gate" > "$dir/out" 2> "$dir/err"; }
judge_plan() {
  JOBS_FILE="$dir/jobs.json" JOBS='["rows-base"]' TABLE="$dir/table.json" NEEDS="$1" bash "$gate" > "$dir/out" 2> "$dir/err"
}
: > "$dir/summary"
pair success skipped
judge || fail "the gate fails a row the hosted machine ran: $(cat "$dir/err")"
grep -F "row $row ran on the hosted machine" "$dir/out" > /dev/null || fail "the gate does not say which machine ran the row"
grep -F "ran on the hosted machine" "$dir/summary" > /dev/null || fail "the summary does not say which machine ran the row"
pair absent success
judge || fail "the gate fails a row the virtual machine ran"
grep -F "ran in the virtual machine" "$dir/out" > /dev/null || fail "the gate does not name the virtual machine"
pair success success
judge || fail "the gate fails a row both ran green"
ok "the gate passes a row one job or both ran green, and says which"
pair absent skipped
if judge; then fail "the gate passes a row that ran on neither machine"; fi
grep -F "ran on neither machine" "$dir/err" > /dev/null || fail "the gate does not say that neither ran: $(cat "$dir/err")"
ok "the gate fails a row that ran on neither"
pair failure success
if judge; then fail "the gate passes a row with a red row step"; fi
ok "the gate fails a row with a red row step, though the other job passed"

# A pair whose virtual machine's job is required: that job has the row's name,
# and the hosted job's name ends in [hosted].
# required <vm row step> <hosted row step>: the two jobs of such a pair.
required() {
  pair "$1" "$2"
  jq --arg row "$row" 'map(if .id == 2 then .name = $row + " [hosted]" else . end)' "$dir/jobs.json" > "$dir/required.json"
  cp "$dir/required.json" "$dir/jobs.json"
}
required success absent
judge || fail "the gate fails a required pair whose hosted job never got a machine: $(cat "$dir/err")"
grep -F "ran in the virtual machine" "$dir/out" > /dev/null || fail "the gate does not say that the virtual machine ran the required row"
required success success
judge || fail "the gate fails a required pair both jobs ran green"
ok "the gate passes a required pair when the virtual machine ran it, with or without the hosted job"
required skipped success
if judge; then fail "the gate passes a required pair that the hosted job alone ran"; fi
grep -F "its virtual machine's job is required" "$dir/err" > /dev/null || fail "the gate does not say that the virtual machine's job is required: $(cat "$dir/err")"
ok "the gate fails a required pair that the hosted job alone ran"
EVENT=pull_request HEAD_REPO=fork/r REPOSITORY=o/r judge || fail "the gate fails a fork's required pair that the hosted job ran"
grep -F "a pull request from a fork" "$dir/out" > /dev/null || fail "the gate does not say why the hosted job alone passes"
if EVENT=pull_request HEAD_REPO=o/r REPOSITORY=o/r judge; then fail "the gate takes a pull request of the repository itself for a fork's"; fi
ok "on a pull request from a fork, and only there, the hosted job alone passes a required pair"
required skipped absent
if EVENT=pull_request HEAD_REPO=fork/r REPOSITORY=o/r judge; then fail "the gate passes a fork's required pair that ran nowhere"; fi
required success failure
if judge; then fail "the gate passes a required pair whose hosted job is red"; fi
ok "a required pair that ran nowhere, or whose hosted job is red, fails, on a fork too"
if JOBS_FILE="$dir/error.json" bash "$gate" > /dev/null 2>&1; then fail "the gate passes on an answer that is no list"; fi
if GH=false REPOSITORY=o/r RUN_ID=1 bash "$gate" > /dev/null 2>&1; then fail "the gate passes when the API fails"; fi
ok "the gate fails when the jobs cannot be read"
pair success skipped
judge_plan '{"rows-base":{"result":"success"}}' || fail "the gate fails a pair of the table that the run holds: $(cat "$dir/err")"
jq 'map(select(.id == 3))' "$dir/jobs.json" > "$dir/lone.json"
cp "$dir/lone.json" "$dir/jobs.json"
if judge_plan '{"rows-base":{"result":"success"}}'; then fail "the gate passes a pair of the table that the run does not hold"; fi
grep -F "holds no pair of jobs" "$dir/err" > /dev/null || fail "the gate does not name the missing pair: $(cat "$dir/err")"
judge_plan '{"rows-base":{"result":"skipped"}}' || fail "the gate asks for the pairs of a job that did not run"
JOBS_FILE="$dir/jobs.json" JOBS='[]' TABLE="$dir/table.json" NEEDS='{}' bash "$gate" > /dev/null 2>&1 || fail "the gate asks for the pairs of a job the plan does not list"
ok "the gate asks for every pair of a listed job that succeeded, and for no other"

echo "judge_pairs_test: all cases pass"
