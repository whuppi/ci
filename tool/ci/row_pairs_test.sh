#!/usr/bin/env bash
# Proves the verdict on a row of two machines offline: the hosted job alone,
# the virtual machine's alone and both are green; neither is none; a row step
# that failed, was cancelled or has not ended is red, whatever the other job
# did; in a pair whose virtual machine's job is required, the hosted job alone
# has a verdict of its own; a job that is no pair has no line; an answer that is no list is refused.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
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
verdict() { JOBS_FILE="$dir/jobs.json" bash "$here/row_pairs.sh"; }
expect() {
  pair "$2" "$3"
  local got
  got="$(verdict)"
  [ "$(printf '%s\n' "$got" | wc -l | tr -d ' ')" = 1 ] || fail "$2 and $3: not one line: $got"
  [ "$(printf '%s' "$got" | cut -f1)" = "$1" ] || fail "$2 and $3: wanted $1, got: $got"
  [ "$(printf '%s' "$got" | cut -f2)" = "$row" ] || fail "$2 and $3: the row is not named: $got"
  ok "hosted $2, virtual machine $3: $1"
}

expect hosted success skipped
expect vm absent success
expect vm skipped success
expect both success success
expect none absent skipped
expect none skipped skipped
expect none gone skipped
expect red failure skipped
expect red failure success
expect red success failure
expect red cancelled skipped
expect red running skipped
expect red absent cancelled

pair success skipped
jq 'map(select(.id != 2))' "$dir/jobs.json" > "$dir/single.json"
[ -z "$(JOBS_FILE="$dir/single.json" bash "$here/row_pairs.sh")" ] || fail "a job that is no pair has a line"
ok "a job that is no pair has no line"
pair success skipped
jq 'map(.name = "caller / " + .name)' "$dir/jobs.json" > "$dir/called.json"
[ "$(JOBS_FILE="$dir/called.json" bash "$here/row_pairs.sh" | cut -f1,2)" = "hosted"$'\t'"caller / $row" ] || fail "the jobs of a called workflow are not paired"
ok "the jobs of a called workflow are paired under their whole name"
pair success skipped
[ "$(JOBS_FILE="$dir/jobs.json" ROW_STEP="Another step" bash "$here/row_pairs.sh" | cut -f1)" = none ] || fail "another row step's name still reads this one"
ok "the row step is the one ROW_STEP names"

# A pair whose virtual machine's job is required: that job has the row's name.
# required <vm row step> <hosted row step>: its verdict.
required() {
  pair "$1" "$2"
  jq --arg row "$row" 'map(if .id == 2 then .name = $row + " [hosted]" else . end)' "$dir/jobs.json" > "$dir/required.json"
  JOBS_FILE="$dir/required.json" bash "$here/row_pairs.sh"
}
expect_required() {
  local got
  got="$(required "$2" "$3")"
  [ "$got" = "$1"$'\t'"$row"$'\t'"$4" ] || fail "required pair, virtual machine $2, hosted $3: wanted $1 and the ids $4, got: $got"
  ok "required pair, virtual machine $2, hosted $3: $1"
}
expect_required vm success absent "2"$'\t'"1"
expect_required vm success skipped "2"$'\t'"1"
expect_required both success success "2"$'\t'"1"
expect_required hosted-alone skipped success "2"$'\t'"1"
expect_required none skipped absent "2"$'\t'"1"
expect_required red success failure "2"$'\t'"1"
expect_required red failure success "2"$'\t'"1"
[ -z "$(required success gone)" ] || fail "a job with no hosted job beside it is a pair"
ok "a job with no hosted job beside it is a plain job, with no line"
echo '{"message":"x"}' > "$dir/error.json"
if JOBS_FILE="$dir/error.json" bash "$here/row_pairs.sh" 2> /dev/null; then fail "an answer that is no list passes"; fi
if JOBS_FILE="$dir/absent.json" bash "$here/row_pairs.sh" 2> /dev/null; then fail "a missing answer passes"; fi
ok "an answer that is no list of jobs is refused"

echo "row_pairs_test: all cases pass"
