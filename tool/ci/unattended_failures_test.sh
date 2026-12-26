#!/usr/bin/env bash
# Proves tool/ci/unattended_failures.sh offline: a stub gh serves fixture JSON
# per API path (applying --jq with real jq) and records every issue and label
# call. Covers the newest run per event, the red classes of a job, a hostile job
# name that must reach the issue only as inert text, an open issue that is
# edited, commented on and closed, a red run the retry may still re-run, and
# DRY_RUN. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
ago() { jq -rn --argjson s "$1" '(now - $s) | strftime("%Y-%m-%dT%H:%M:%SZ")'; }
t_old=$(ago $((3 * 86400)))
t_new=$(ago 86400)
t_upd=$(ago $((86400 - 600)))
t_now=$(ago 300)

mkdir -p "$dir/f"
echo '{"workflows":[{"id":7,"name":"Checks"}]}' > "$dir/f/workflows"
cat > "$dir/f/jobs201" <<'EOF'
{"jobs":[
 {"id":9001,"name":"pkg: Web (macos-arm64)","conclusion":"failure","runner_id":0,"steps":[]},
 {"id":9002,"name":"pkg: Core","conclusion":"failure","runner_id":31,"steps":[{"name":"checkout","conclusion":"success"},{"name":"make test","conclusion":"failure"},{"name":"later","conclusion":"failure"}]},
 {"id":9003,"name":"pkg: Slow","conclusion":"cancelled","runner_id":32,"steps":[{"name":"build","conclusion":"cancelled"}]},
 {"id":9004,"name":"x `$(touch /tmp/pwned)` @everyone <b>","conclusion":"failure","runner_id":null,"steps":[]},
 {"id":9005,"name":"pkg: Idle","conclusion":"cancelled","runner_id":33,"steps":[{"name":"wait","conclusion":"cancelled"}]},
 {"id":9006,"name":"ok row","conclusion":"success","runner_id":34,"steps":[]}]}
EOF
echo '{"jobs":[{"id":9101,"name":"old red job","conclusion":"failure","runner_id":0,"steps":[]}]}' > "$dir/f/jobs301"
echo '[{"annotation_level":"failure","message":"The job has exceeded the maximum execution time of 10m0s"}]' > "$dir/f/ann9005"
echo '{"jobs":[{"id":9401,"name":"retry pending job","conclusion":"failure","runner_id":40,"steps":[{"name":"make","conclusion":"failure"}]}]}' > "$dir/f/jobs401"

cat > "$dir/gh" <<'EOF'
#!/usr/bin/env bash
f="$FIX"; log="$LOG"
if [ "$1" = api ]; then
  path="$2"; expr=.
  shift 2
  while [ $# -gt 0 ]; do [ "$1" = --jq ] && expr="$2"; shift; done
  case "$path" in
    */actions/workflows) file=workflows ;;
    */workflows/7/runs*) file=runs ;;
    */runs/*/jobs*) id=${path#*/runs/}; file=jobs${id%%/*} ;;
    */check-runs/*) id=${path#*/check-runs/}; file=ann${id%%/*} ;;
  esac
  jq -r "$expr" "$f/$file"
  exit 0
fi
printf '%s\n' "$*" >> "$log"
case "$1 $2" in
  "issue list") [ -e "$f/issue" ] && echo 5 || true ;;
  "issue view") cat "$f/issue_body" ;;
  "issue create") echo "https://github.com/o/r/issues/7" ;;
  "label list") [ -e "$f/nolabel" ] || echo ledger-unattended ;;
esac
exit 0
EOF
chmod +x "$dir/gh"

# runs ROW...: writes the runs fixture; a row is id,event,created,updated,attempt,conclusion
runs() {
  local row out="" sep=""
  for row in "$@"; do
    IFS=, read -r id event created updated attempt conclusion <<< "$row"
    out+="$sep{\"id\":$id,\"event\":\"$event\",\"created_at\":\"$created\",\"updated_at\":\"$updated\",\"run_attempt\":$attempt,\"conclusion\":\"$conclusion\"}"
    sep=","
  done
  printf '{"workflow_runs":[%s]}\n' "$out" > "$dir/f/runs"
}
# run_script [ENV=VALUE...]: runs the script on the fixtures; sets $out, $status, $log
run_script() {
  : > "$dir/log"
  status=0
  out=$(env GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" "$@" bash "$here/unattended_failures.sh" o/r dev "Checks" 2>&1) || status=$?
  log=$(cat "$dir/log")
}
base_red() {
  runs "201,schedule,$t_new,$t_upd,2,failure" "202,push,$t_new,$t_upd,1,success" \
    "203,pull_request,$t_now,$t_now,1,failure" "204,workflow_dispatch,$t_now,$t_now,1,failure"
}
count() { printf '%s\n' "$1" | grep -c "$2" || true; }

# check NAME COMMAND...: runs the command; its status is the verdict.
check() { local name="$1"; shift; if "$@"; then echo "ok: $name"; else echo "FAIL: $name" >&2; exit 1; fi; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }  # passes: a predicate answers yes
lacks() { ! has "$1" "$2"; }
equals() { [ "$1" = "$2" ]; }
no_change() { lacks "$1" "issue create" && lacks "$1" "issue edit" && lacks "$1" "issue comment" && lacks "$1" "issue close" && lacks "$1" "label create"; }

# 1-3: the newest schedule run is red
rm -f "$dir/f/issue"
base_red
run_script
check "1 red newest schedule run: an issue is created" has "$log" "issue create --repo o/r --title Unattended CI runs are red --label ledger-unattended"
check "1 the body holds the job name" has "$log" '`pkg: Core`'
check "1 the body holds the runs marker" has "$log" "<!-- runs: 201 -->"
check "1 the body links the run" has "$log" "https://github.com/o/r/actions/runs/201"
check "1 the label is checked before the issue" has "$log" "label list --repo o/r --limit 500 --json name --jq .[].name"
rm -f "$dir/f/issue"
: > "$dir/f/nolabel"
base_red
run_script
rm -f "$dir/f/nolabel"
check "1 a missing label stops the run and says to run the label sync" has "$out" "label ledger-unattended is not in o/r: run the label sync"
check "1 a missing label makes no issue" lacks "$log" "issue create"
rm -f "$dir/f/issue"
base_red
run_script
check "1 the summary names the issue" has "$out" "1 red; issue #7"
check "1 pull_request and workflow_dispatch runs are not in the body" lacks "$log" "runs/203"
check "2 a job with no runner and no steps is listed as no runner" has "$log" '`pkg: Web (macos-arm64)`: no runner ([job](https://github.com/o/r/actions/runs/201/job/9001))'
check "2 a null runner and no steps is no runner too" has "$log" ': no runner ([job](https://github.com/o/r/actions/runs/201/job/9004))'
check "2 a failed job names its first failed step" has "$log" '`pkg: Core`: failed at step `make test`'
check "2 a cancelled job with steps is cancelled" has "$log" '`pkg: Slow`: cancelled'
check "2 a cancelled job past its limit is timed out at it" has "$log" '`pkg: Idle`: timed out at its limit of 10m0s ([job]'
check "2 a cancelled job with no timeout annotation stays cancelled" has "$log" '`pkg: Slow`: cancelled ([job]'
check "2 a passing job is left out" lacks "$log" "ok row"
check "3 a hostile name loses its command" lacks "$log" '$(touch'
check "3 a hostile name loses its mention" lacks "$log" "@everyone"
check "3 a hostile name loses its markup" lacks "$log" "<b>"
check "3 nothing ran from a name" test ! -e /tmp/pwned

# 4: an older run is red, the newest of the pair is green
runs "301,schedule,$t_old,$t_old,2,failure" "302,schedule,$t_new,$t_new,1,success"
run_script
check "4 an older red run with a newer green one creates nothing" no_change "$log"

# 5: pull_request and workflow_dispatch runs are ignored
runs "501,pull_request,$t_new,$t_new,1,failure" "502,workflow_dispatch,$t_new,$t_new,1,failure" "503,push,$t_new,$t_new,1,success"
run_script
check "5 red pull_request and workflow_dispatch runs create nothing" no_change "$log"
check "5 they are not counted as pairs" has "$out" "1 pairs, 0 red"

# 6 and 7: an open issue
echo '<!-- runs: 201 -->' > "$dir/f/issue_body"
touch "$dir/f/issue"
base_red
run_script
check "6 the same red runs: the body is edited" has "$log" "issue edit 5 --repo o/r --body"
check "6 the same red runs: no comment" lacks "$log" "issue comment"
check "6 the same red runs: no new issue" lacks "$log" "issue create"
echo '<!-- runs: 150 -->' > "$dir/f/issue_body"
run_script
check "7 a different red run: the body is edited" has "$log" "issue edit 5 --repo o/r --body"
check "7 a different red run: one comment" equals "$(count "$log" 'issue comment')" 1
check "7 the comment links the run" has "$log" "issue comment 5 --repo o/r --body **Red unattended runs:**"

# 8 and 9: every pair green
runs "801,schedule,$t_new,$t_new,1,success" "802,push,$t_new,$t_new,1,success"
run_script
check "8 green again with an open issue: one Green again comment" equals "$(count "$log" 'Green again:')" 1
check "8 the comment links the newest run of each pair" has "$log" "https://github.com/o/r/actions/runs/802"
check "8 the issue is closed" has "$log" "issue close 5 --repo o/r"
check "8 the comment comes before the close" test "$(printf '%s\n' "$log" | grep -n 'Green again' | cut -d: -f1 | sed -n 1p)" -lt "$(printf '%s\n' "$log" | grep -n 'issue close' | cut -d: -f1 | sed -n 1p)"
rm -f "$dir/f/issue"
run_script
check "9 green with no issue: no issue call" no_change "$log"

# 10: a red first attempt the retry may still re-run
runs "401,schedule,$t_now,$t_now,1,failure"
run_script
check "10 a red first attempt updated five minutes ago: no call at all" equals "$log" ""
check "10 it exits 0" equals "$status" 0
check "10 it says why" has "$out" "may still be re-run"

# 11: DRY_RUN
base_red
run_script DRY_RUN=1
check "11 DRY_RUN prints the body" has "$out" "<!-- runs: 201 -->"
check "11 DRY_RUN makes no call" equals "$log" ""

# 12: bad input exits 2
bad() { local s=0; GH="$dir/gh" bash "$here/unattended_failures.sh" "$@" >/dev/null 2>&1 || s=$?; [ "$s" = 2 ]; }
check "12 a bad repo exits 2" bad "o/r;x" dev "Checks"
check "12 a bad branch exits 2" bad o/r 'de v;' "Checks"
check "12 no workflow name exits 2" bad o/r dev

# 13 and 14: a name with no workflow stops the run before any issue is touched
: > "$dir/log"
status=0
out=$(env GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/unattended_failures.sh" o/r dev Absent 2>&1) || status=$?
log=$(cat "$dir/log")
check "13 a name with no workflow exits 1" equals "$status" 1
check "13 it names the name and the workflows the repository has" has "$out" "no workflow named 'Absent' in o/r; its workflows are: Checks"
check "13 it touches no issue" no_change "$log"
: > "$dir/log"
status=0
out=$(env GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/unattended_failures.sh" o/r dev "Checks" Absent 2>&1) || status=$?
log=$(cat "$dir/log")
check "14 a missing name after a present one exits 1 too" equals "$status" 1
check "14 it touches no issue" no_change "$log"

echo "unattended_failures_test: all cases pass"
