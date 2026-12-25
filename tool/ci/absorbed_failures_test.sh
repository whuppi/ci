#!/usr/bin/env bash
# Proves tool/ci/absorbed_failures.sh offline: a stub gh serves fixture JSON per
# API path (applying --jq with real jq) and records the issue calls. Covers the
# 30-day counts, the window, runs retried with no failed first attempt, and a
# hostile job name that must reach the issue only as inert text. Run by
# `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
recent=$(jq -rn '(now - 2 * 86400) | strftime("%Y-%m-%dT%H:%M:%SZ")')
older=$(jq -rn '(now - 20 * 86400) | strftime("%Y-%m-%dT%H:%M:%SZ")')

mkdir -p "$dir/f"
echo '{"workflows":[{"id":7,"name":"Checks"}]}' > "$dir/f/workflows"
cat > "$dir/f/runs" <<EOF
{"workflow_runs":[
 {"id":101,"run_attempt":2,"created_at":"$recent"},
 {"id":102,"run_attempt":2,"created_at":"$older"},
 {"id":103,"run_attempt":1,"created_at":"$recent"},
 {"id":104,"run_attempt":2,"created_at":"$recent"},
 {"id":105,"run_attempt":3,"created_at":"$recent"}]}
EOF
cat > "$dir/f/jobs101" <<'EOF'
{"jobs":[{"id":9001,"name":"pkg: Web (macos-arm64)","conclusion":"failure","steps":[{"name":"make","conclusion":"failure"}]},
 {"id":9002,"name":"x `$(touch /tmp/pwned)` @everyone <b>","conclusion":"failure","steps":[]},
 {"id":9003,"name":"ok row","conclusion":"success","steps":[]}]}
EOF
echo '{"jobs":[{"id":9101,"name":"pkg: Web (macos-arm64)","conclusion":"failure","steps":[]}]}' > "$dir/f/jobs102"
cat > "$dir/f/jobs104" <<'EOF'
{"jobs":[{"id":9301,"name":"cancelled row","conclusion":"cancelled","runner_name":"GitHub Actions 3","steps":[]},
 {"id":9302,"name":"timed out row","conclusion":"cancelled","runner_name":"GitHub Actions 4","steps":[{"name":"make","conclusion":"cancelled"}]}]}
EOF
echo '{"jobs":[{"id":9501,"name":"capability: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]}]}' > "$dir/f/jobs105a1"
echo '{"jobs":[{"id":9502,"name":"capability: Safari (macos-arm64)","conclusion":"cancelled","runner_name":null,"steps":[]}]}' > "$dir/f/jobs105a2"
echo '[{"annotation_level":"failure","message":"The job was canceled by a user"}]' > "$dir/f/ann9301"
echo '[{"annotation_level":"failure","message":"The job has exceeded the maximum execution time of 10m0s"}]' > "$dir/f/ann9302"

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
    */runs/105/attempts/*/jobs*) a=${path#*/attempts/}; file=jobs105a${a%%/*} ;;
    */runs/*/attempts/1/jobs*) id=${path#*/runs/}; file=jobs${id%%/*} ;;
    */check-runs/*) id=${path#*/check-runs/}; file=ann${id%%/*} ;;
  esac
  jq -r "$expr" "$f/$file"
  exit 0
fi
printf '%s\n' "$*" >> "$log"
case "$1 $2" in
  "issue list") ;;
  "issue create") echo "https://github.com/o/r/issues/5" ;;
  "label list") [ -e "$f/nolabel" ] || echo ledger-absorbed ;;
esac
EOF
chmod +x "$dir/gh"

# check NAME COMMAND...: runs the command; its status is the verdict.
check() { local name="$1"; shift; if "$@"; then echo "ok: $name"; else echo "FAIL: $name" >&2; exit 1; fi; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }  # passes: a predicate answers yes
lacks() { ! has "$1" "$2"; }
refused() { ! GH="$dir/gh" bash "$here/absorbed_failures.sh" "o/r;x" 7 "Checks" 2>/dev/null; }

out=$(GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/absorbed_failures.sh" o/r 7 "Checks")
log=$(cat "$dir/log")
check "counts the 30 days, highest first" has "$log" '2 × `Checks / pkg: Web (macos-arm64)`'
check "a run whose first attempt only cancelled is no failure" lacks "$log" "cancelled row"
check "the window holds the recent run" has "$log" "runs/101/job/9001"
check "the window leaves out the older run" lacks "$log" "runs/102/job/9101"
check "names the failed step" has "$log" 'at step `make`'
check "a hostile name loses its command" lacks "$log" '$(touch'
check "a hostile name loses its mention" lacks "$log" "@everyone"
check "a hostile name loses its markup" lacks "$log" "<b>"
check "nothing ran from a name" test ! -e /tmp/pwned
check "creates the issue when none is open" has "$log" "issue create --repo o/r"
check "a job never given a machine in attempt 1 is listed" has "$log" "runs/105/job/9501"
check "and one in attempt 2, a later attempt" has "$log" "[attempt 2](https://github.com/o/r/actions/runs/105/job/9502)"
check "says why it is listed" has "$log" "never got a machine"
check "a job a person cancelled on a machine is no failure" lacks "$log" "cancelled row"
check "a job cancelled at its limit is an absorbed failure" has "$log" "runs/104/job/9302"
check "and says it timed out at its limit" has "$log" ": timed out at its limit of 10m0s"
check "the person's cancel beside it stays no failure" lacks "$log" "runs/104/job/9301"
check "reports its counts" has "$out" "6 in 30 days, 5 in the window"

: > "$dir/log"
echo '{"workflow_runs":[]}' > "$dir/f/runs"
GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/absorbed_failures.sh" o/r 7 "Checks" >/dev/null
log=$(cat "$dir/log")
check "no comment for an empty window" lacks "$log" "issue comment"
check "bad input is refused" refused

: > "$dir/log"
echo '{"workflows":[{"id":7,"name":"Checks"}]}' > "$dir/f/workflows"
echo '{"workflow_runs":[]}' > "$dir/f/runs"
: > "$dir/log"
GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/absorbed_failures.sh" o/r 7 "Checks" >/dev/null
check "the label is checked before the list" has "$(cat "$dir/log")" "label list --repo o/r --limit 500 --json name --jq .[].name"
check "and never created" lacks "$(cat "$dir/log")" "label create"
: > "$dir/f/nolabel"
out=$(GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/absorbed_failures.sh" o/r 7 "Checks" 2>&1) && status=0 || status=$?
rm -f "$dir/f/nolabel"
check "a missing label stops the run and says to run the label sync" has "$out" "label ledger-absorbed is not in o/r: run the label sync"
[ "$status" = 1 ] || { echo "FAIL: a missing label exited $status, expected 1" >&2; exit 1; }

: > "$dir/log"
status=0
out=$(GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/absorbed_failures.sh" o/r 7 "Absent" 2>&1) || status=$?
check "a name with no workflow exits 1" test "$status" = 1
check "it names the name and the workflows the repository has" has "$out" "no workflow named 'Absent' in o/r; its workflows are: Checks"
check "it creates no issue" lacks "$(cat "$dir/log")" "issue create"

echo "absorbed_failures_test: all cases pass"
