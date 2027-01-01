#!/usr/bin/env bash
# Tests: decide_vm.sh ask_vm.sh
# Proves the virtual machine's choice offline, case by case: a fork skips; a
# re-run claims at once; a hosted job with its machine, or one that passed, is
# left the row; a required job runs whatever the hosted job does, but for a
# fork, and claims nothing; one without a machine waits until it is two minutes old and is
# then claimed from; one that ended without success is claimed from; and every
# doubt (no answer, no such job, two such jobs, no creation time, no clock)
# means run. Then ask_vm.sh against a gh that answers from a file: it writes
# the result and, only when it runs the row, the claim.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

row="app: Test (mac-arm64)"
# 2026-01-01T00:00:00Z
born=1767225600

# jobs <status> <conclusion> [<name>]: one hosted job and the virtual machine's.
jobs() {
  jq -n --arg s "$1" --arg c "$2" --arg n "${3:-$row}" --arg vm "$row [VM]" '
    [ {id: 1, name: $n, status: $s, conclusion: (if $c == "" then null else $c end), created_at: "2026-01-01T00:00:00Z"},
      {id: 2, name: $vm, status: "in_progress", conclusion: null, created_at: "2026-01-01T00:00:00Z"} ]' > "$dir/jobs.json"
}
# word [<VAR=value>...]: the first word decide_vm.sh prints.
word() {
  env JOBS_FILE="$dir/jobs.json" PARTNER="$row" NOW="$((born + 30))" RUN_ATTEMPT=1 FORK=false "$@" \
    bash "$here/decide_vm.sh" | cut -f1
}
expect() {
  local want="$1" what="$2"
  shift 2
  local got
  got="$(word "$@")"
  [ "$got" = "$want" ] || fail "$what: wanted $want, got '$got'"
  ok "$what: $want"
}

jobs queued ""
expect skip "a pull request from a fork" FORK=true
expect run "a re-run claims at once" RUN_ATTEMPT=2
expect always "a required job runs whatever the hosted job does" REQUIRED=true
expect always "a required job runs on a re-run too, and claims nothing" REQUIRED=true RUN_ATTEMPT=2
expect skip "a required job on a pull request from a fork" REQUIRED=true FORK=true
expect wait "a hosted job without a machine, 30 seconds old"
expect wait "a hosted job without a machine, 119 seconds old" NOW="$((born + 119))"
expect run "a hosted job without a machine, 120 seconds old" NOW="$((born + 120))"
expect wait "a longer wait, when it is set" NOW="$((born + 120))" WAIT_SECONDS=300
jobs in_progress ""
expect leave "a hosted job with its machine"
expect leave "a hosted job with its machine, long after the wait" NOW="$((born + 900))"
jobs completed success
expect leave "a hosted job that passed"
jobs completed failure
expect run "a hosted job that failed"
jobs completed cancelled
expect run "a hosted job that was cancelled with no machine"
jobs queued "" "caller / $row"
expect wait "a hosted job of a called workflow is found by the end of its name"
jobs queued "" "another row"
expect run "no hosted job in the run"
jobs queued ""
jq '. + [.[0]]' "$dir/jobs.json" > "$dir/two.json"
expect run "two hosted jobs of one name" JOBS_FILE="$dir/two.json"
jq '.[0] |= del(.created_at)' "$dir/jobs.json" > "$dir/unborn.json"
expect run "a hosted job with no creation time" JOBS_FILE="$dir/unborn.json"
: > "$dir/empty.json"
expect run "an answer that is empty" JOBS_FILE="$dir/empty.json"
echo '{"message":"Server Error"}' > "$dir/error.json"
expect run "an answer that is an error" JOBS_FILE="$dir/error.json"
expect run "an answer that is not there" JOBS_FILE="$dir/absent.json"
expect run "no clock" NOW=
expect run "no name of the hosted row" PARTNER=
expect run "an attempt that is no number" RUN_ATTEMPT=x

# The wrapper, with a gh that prints the jobs of a file, one a line, or fails.
cat > "$dir/gh" <<'GH'
#!/usr/bin/env bash
[ -f "$GH_ANSWER" ] || exit 1
jq -c '.[]' "$GH_ANSWER"
GH
chmod +x "$dir/gh"
# ask [<VAR=value>...]: the run result ask_vm.sh writes; the claim is in $dir/claim/claim.txt.
ask() {
  rm -rf "$dir/claim" "$dir/result"
  env GH="$dir/gh" GH_ANSWER="$dir/jobs.json" REPOSITORY=o/r RUN_ID=7 RUN_ATTEMPT=1 PARTNER="$row" EVENT=push HEAD_REPO= \
    CLAIM_FILE="$dir/claim/claim.txt" RESULT_FILE="$dir/result" SWITCH_PAUSE=0 SWITCH_LOOKS=3 "$@" \
    bash "$here/ask_vm.sh" > "$dir/out" || fail "ask_vm.sh failed: $(cat "$dir/out")"
  sed -n 's/^run=//p' "$dir/result"
}

jobs in_progress ""
[ "$(ask)" = false ] || fail "the wrapper runs the row although the hosted job has its machine"
[ "$(sed -n 's/^claim=//p' "$dir/result")" = false ] || fail "the wrapper says it claimed a row it leaves"
[ "$(ask REQUIRED=true)" = true ] || fail "a required job leaves the row to a hosted job with its machine"
[ ! -e "$dir/claim/claim.txt" ] && [ "$(sed -n 's/^claim=//p' "$dir/result")" = false ] || fail "a required job claims its row, which would end the hosted job"
ok "a required job runs the row beside a hosted job with its machine, and claims nothing"
[ ! -e "$dir/claim/claim.txt" ] || fail "the wrapper claims a row it leaves"
ok "the wrapper leaves the row and claims nothing when the hosted job has its machine"

jobs completed cancelled
[ "$(ask)" = true ] || fail "the wrapper leaves a row whose hosted job was cancelled"
[ "$(cat "$dir/claim/claim.txt")" = "$row" ] || fail "the wrapper wrote no claim"
[ "$(sed -n 's/^claim=//p' "$dir/result")" = true ] || fail "the wrapper does not say that it claimed"
ok "the wrapper claims and runs the row when the hosted job ended without a machine"

[ "$(ask GH_ANSWER="$dir/absent.json")" = true ] || fail "the wrapper leaves the row when the API fails"
[ -s "$dir/claim/claim.txt" ] || fail "the wrapper wrote no claim when the API failed"
ok "the wrapper claims and runs the row when the API fails"

jobs queued ""
jq '.[0].created_at = (now + 3600 | todate)' "$dir/jobs.json" > "$dir/young.json"
[ "$(ask GH_ANSWER="$dir/young.json")" = true ] || fail "the wrapper leaves the row when its looks are used up"
[ "$(grep -c 'has had no machine' "$dir/out")" = 3 ] || fail "the wrapper did not look three times: $(cat "$dir/out")"
ok "the wrapper runs the row when its looks are used up"

jobs queued ""
[ "$(ask EVENT=pull_request HEAD_REPO=fork/r)" = false ] || fail "the wrapper runs the row on a fork's pull request"
[ "$(ask REQUIRED=true EVENT=pull_request HEAD_REPO=fork/r)" = false ] || fail "a required job runs the row on a fork's pull request"
[ ! -e "$dir/claim/claim.txt" ] || fail "the wrapper claims on a fork's pull request"
ok "the wrapper leaves the row on a pull request from a fork"

echo "decide_vm_test: all cases pass"
