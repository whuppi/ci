#!/usr/bin/env bash
# Proves tool/ci/retry_run.sh offline: a stub gh serves fixture JSON per API
# path (applying --jq with real jq), fails the annotations read on request, and
# records every rerun call. Covers: attempt 1 re-running failed jobs once,
# attempt 1 re-running a run whose only red marks are jobs GitHub dropped, a
# cancelled run never re-run unless a job timed out, a person-cancelled job never
# re-run, a timed-out job a failure in a later attempt, a later
# attempt re-running only the dropped jobs by id, a real failure of a later
# attempt left red, the attempt bound, a run re-run only while it is the newest of its
# workflow on its ref, whether a push, the schedule, a person or a pull request started it
# or a newer one, a pull request's run re-run only while its
# commit is still the head of a pull request, an unreadable annotations read falling
# back to the shape, a call GitHub answers with a 5xx tried again within the
# bound and one it answers with a 4xx not, a re-run GitHub took although it
# answered 5xx not asked for twice, and bad input refused. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/f"

cat > "$dir/gh" <<'EOF'
#!/usr/bin/env bash
f="$FIX"; log="$LOG"
# answers <name>: an error answer while $f/<name>.answers holds a line: its first
# line is the status, and is taken off. `always` in front of it stays.
answers() {
  [ -s "$f/$1.answers" ] || return 0
  read -r first second < "$f/$1.answers"
  printf '%s\n' "$1" >> "$f/refused"
  if [ "$first" = always ]; then first="$second"; else sed 1d "$f/$1.answers" > "$f/left"; cp "$f/left" "$f/$1.answers"; fi
  echo "gh: an answer of the stub (HTTP $first)" >&2
  exit 1
}
if [ "$1" = api ]; then
  path="$2"; expr=.
  shift 2
  while [ $# -gt 0 ]; do [ "$1" = --jq ] && expr="$2"; shift; done
  case "$path" in
    */actions/runs/[0-9]*/*) file=jobs ;;
    */actions/runs/[0-9]*) file=run ;;
    */actions/workflows/*/runs\?*) file=runs; printf '%s\n' "$path" > "$f/runs.asked" ;;
    */pulls\?*) file=pulls; printf '%s\n' "$path" > "$f/pulls.asked" ;;
    */check-runs/*) id=${path#*/check-runs/}; file=ann${id%%/*} ;;
  esac
  answers "$file"
  if [ ! -f "$f/$file" ]; then echo "stub gh: no fixture $file for $path" >&2; exit 1; fi
  if [ -f "$f/$file.fail" ]; then echo "stub gh: refusing $file" >&2; exit 1; fi
  jq -r "$expr" "$f/$file"
  exit 0
fi
if [ -s "$f/rerun.taken" ]; then cp "$f/rerun.taken" "$f/run"; fi
answers rerun
printf '%s\n' "$*" >> "$log"
EOF
chmod +x "$dir/gh"
export RETRY_GITHUB_LIMIT=20 RETRY_GITHUB_PAUSE=0.1

check() { local name="$1"; shift; if "$@"; then echo "ok: $name"; else echo "FAIL: $name" >&2; exit 1; fi; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }  # passes: a predicate answers yes
lacks() { ! has "$1" "$2"; }

# place <event> <head repository>: where a run stands, as the API says it
place() { printf '"workflow_id":7,"run_number":10,"event":"%s","head_branch":"feat/a+b","head_repository":{"full_name":"%s","owner":{"login":"%s"}}' "$1" "$2" "${2%/*}"; }
set_run() { # conclusion attempt [event]
  printf '{"conclusion":"%s","run_attempt":%s,%s}' "$1" "$2" "$(place "${3:-push}" o/r)" > "$dir/f/run"
}
# set_runs <number:event:head repository>...: the workflow's runs on the branch
set_runs() {
  local run items=""
  for run in "$@"; do
    IFS=: read -r number event source <<< "$run"
    items="$items${items:+,}{\"run_number\":$number,\"event\":\"$event\",\"head_repository\":{\"full_name\":\"$source\"}}"
  done
  printf '{"workflow_runs":[%s]}' "$items" > "$dir/f/runs"
}
set_runs 10:push:o/r

cat > "$dir/f/jobs" <<'EOF'
{"jobs":[
 {"database_id":5001,"name":"pkg: Web (macos-arm64)","conclusion":"failure","runner_name":"GitHub Actions 1","steps":[{"name":"make","conclusion":"failure"}]},
 {"database_id":5002,"name":"pkg: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]},
 {"database_id":5003,"name":"pkg: Row (ubuntu-x64)","conclusion":"success","runner_name":"GitHub Actions 2","steps":[{"name":"make","conclusion":"success"}]}]}
EOF
echo '[{"annotation_level":"failure","message":"The job was not acquired by Runner of type hosted even after multiple attempts"}]' > "$dir/f/ann5002"
echo '[{"annotation_level":"failure","message":"The job was canceled in the queue."}]' > "$dir/f/ann5003"
echo '[{"annotation_level":"failure","message":"Canceling since a higher priority waiting request for CI-refs/heads/main exists"}]' > "$dir/f/ann5004"

run_case() { # captures the script's output and error
  : > "$dir/log"
  out=$(GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/retry_run.sh" o/r 42 2>&1)
  log=$(cat "$dir/log")
}

# attempt 1: failed jobs and a dropped job, one --failed re-run
set_run failure 1
run_case
check "attempt 1 re-runs the failed jobs" has "$log" "run rerun 42 --repo o/r --failed"
check "attempt 1 names the dropped job" has "$out" "jobs left without a machine: 5002"

# attempt 1: no failed job, only the dropped one (this repository's own case)
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[
 {"database_id":5002,"name":"pkg: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]},
 {"database_id":5003,"name":"pkg: Row (ubuntu-x64)","conclusion":"success","runner_name":"GitHub Actions 2","steps":[]}]}
EOF
run_case
check "attempt 1 re-runs even with no failed job of its own" has "$log" "run rerun 42 --repo o/r --failed"

# a cancelled run is never re-run
set_run cancelled 1
run_case
check "a cancelled run is left alone" lacks "$log" "rerun"
check "and the message says why" has "$out" "a cancelled or green run is never re-run"

# a cancelled run with a job cancelled at its timeout-minutes is retried as a failure
echo '[{"annotation_level":"failure","message":"The job has exceeded the maximum execution time of 10m0s"}]' > "$dir/f/ann5005"
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[
 {"database_id":5005,"name":"pkg: Idle (ubuntu-x64)","conclusion":"cancelled","runner_name":"GitHub Actions 5","steps":[{"name":"wait","conclusion":"cancelled"}]},
 {"database_id":5003,"name":"pkg: Row (ubuntu-x64)","conclusion":"success","runner_name":"GitHub Actions 2","steps":[]}]}
EOF
set_run cancelled 1
run_case
check "a cancelled run with a timed-out job is re-run" has "$log" "run rerun 42 --repo o/r --failed"
check "its timed-out job is never called dropped" has "$out" "jobs left without a machine: none"

# a timed-out job in a later attempt is a failure: nothing is re-run by id
set_run cancelled 2
run_case
check "a later attempt never re-runs a timed-out job by id" lacks "$log" "--job 5005"
check "and a real failure keeps the run red" has "$out" "a real failure keeps the run red"

# attempt 1: a person-cancelled queued job is not a dropped job
set_run failure 1
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[
 {"database_id":5003,"name":"pkg: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]},
 {"database_id":5004,"name":"pkg: Web (windows-x64)","conclusion":"cancelled","runner_name":"","steps":[]}]}
EOF
run_case
check "a person-cancelled job prints its own line" has "$out" "job 5003 was cancelled on purpose"
check "a superseded job prints its own line" has "$out" "job 5004 was cancelled on purpose"
check "with no machineless job and no failure nothing reruns" lacks "$log" "rerun"

# attempt 2: only the dropped job is re-run, by its id, never --failed
set_run failure 2
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[
 {"database_id":5001,"name":"pkg: Web (macos-arm64)","conclusion":"failure","runner_name":"GitHub Actions 1","steps":[{"name":"make","conclusion":"failure"}]},
 {"database_id":5002,"name":"pkg: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]}]}
EOF
run_case
check "attempt 2 re-runs the dropped job by id" has "$log" "run rerun 42 --repo o/r --job 5002"
check "attempt 2 never re-runs the real failure" lacks "$log" "--failed"

# attempt 2: a real failure and no dropped job stays red
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[{"database_id":5001,"name":"pkg: Web (macos-arm64)","conclusion":"failure","runner_name":"GitHub Actions 1","steps":[{"name":"make","conclusion":"failure"}]}]}
EOF
run_case
check "a second real failure keeps the run red" has "$out" "a real failure keeps the run red"
check "and nothing reruns" lacks "$log" "rerun"

# the attempt bound
set_run failure 4
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[{"database_id":5002,"name":"pkg: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]}]}
EOF
run_case
check "past the bound the run is left red" has "$out" "has used its 4 attempts"
check "and nothing reruns" lacks "$log" "rerun"

# an unreadable annotations read falls back to the shape
touch "$dir/f/ann5002.fail"
set_run failure 2
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[{"database_id":5002,"name":"pkg: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]}]}
EOF
run_case
check "an unreadable annotations read still re-runs the shape" has "$log" "run rerun 42 --repo o/r --job 5002"
check "and says the read failed" has "$out" "job 5002 annotations unreadable"
rm "$dir/f/ann5002.fail"

# a pull request's run: the timed-out run of a commit that a newer push
# replaced is left alone, and the same run is re-run while its commit is the head
set_pull_run() { # conclusion attempt
  printf '{"conclusion":"%s","run_attempt":%s,"head_sha":"aaa1",%s}' "$1" "$2" "$(place pull_request someone/r)" > "$dir/f/run"
}
set_runs 10:pull_request:someone/r
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[
 {"database_id":5005,"name":"pkg: Idle (ubuntu-x64)","conclusion":"cancelled","runner_name":"GitHub Actions 5","steps":[{"name":"wait","conclusion":"cancelled"}]},
 {"database_id":5002,"name":"pkg: iOS (macos-arm64)","conclusion":"cancelled","runner_name":"","steps":[]}]}
EOF
for attempt in 1 2; do
  set_pull_run cancelled "$attempt"
  echo '[{"head":{"sha":"bbb2"}},{"head":{"sha":"aaa11"}}]' > "$dir/f/pulls"
  run_case
  check "attempt $attempt of a replaced commit's run is left alone" lacks "$log" "rerun"
  check "and the message names the commit" has "$out" "commit aaa1, which is the head of no pull request any more"
  echo '[{"head":{"sha":"bbb2"}},{"head":{"sha":"aaa1"}}]' > "$dir/f/pulls"
  run_case
  check "attempt $attempt of the head commit's run is re-run" has "$log" "run rerun 42 --repo o/r"
done
check "the pull requests of the run's own branch are asked for" has "$(cat "$dir/f/pulls.asked")" "pulls?state=all&per_page=100&head=someone%3Afeat%2Fa%2Bb"
touch "$dir/f/pulls.fail"
unread() { ! GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/retry_run.sh" o/r 42 >/dev/null 2>&1; }
: > "$dir/log"
check "a pull request list that cannot be read fails the step" unread
check "and nothing reruns" lacks "$(cat "$dir/log")" "rerun"

# a run is re-run only while it is the newest of its workflow on its ref, whatever started it:
# the new attempt of an older one joins the ref's concurrency group and cancels the newer
set_run failure 1
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[{"database_id":5001,"name":"pkg: Web (macos-arm64)","conclusion":"failure","runner_name":"GitHub Actions 1","steps":[{"name":"make","conclusion":"failure"}]}]}
EOF
rm "$dir/f/pulls.fail"
for event in push schedule workflow_dispatch; do
  set_run failure 1 "$event"
  set_runs 11:workflow_dispatch:o/r 10:"$event":o/r
  run_case
  check "a run a $event started, with a newer run on its ref, is left alone" lacks "$log" "rerun"
  check "and the message names both numbers" has "$out" "is number 10 of its workflow, and the newest on its ref is 11"
  set_runs 10:"$event":o/r 9:push:o/r
  run_case
  check "the newest run a $event started is re-run" has "$log" "run rerun 42 --repo o/r --failed"
done
check "the workflow's runs on the run's branch are asked for" has "$(cat "$dir/f/runs.asked")" "actions/workflows/7/runs?branch=feat%2Fa%2Bb&per_page=100"
# a pull request's runs are on another ref than the branch's, and a fork's branch is its own
set_run failure 1
set_runs 12:pull_request:o/r 11:push:someone/r 10:push:o/r
run_case
check "a newer run of the pull request or of a fork's branch cancels nothing, so the run is re-run" has "$log" "run rerun 42 --repo o/r --failed"
set_runs 9:push:o/r
run_case
check "a list that does not hold the run says nothing about newer ones, so nothing reruns" lacks "$log" "rerun"
rm "$dir/f/runs"
: > "$dir/log"
check "runs that cannot be read fail the step" unread
check "and nothing reruns" lacks "$(cat "$dir/log")" "rerun"
set_runs 10:push:o/r

# a call that GitHub answers with a 5xx is tried again, whatever it reads
times() { grep -c -- "$1" "$dir/f/refused" 2>/dev/null || true; }
set_run failure 1
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[{"database_id":5001,"name":"pkg: Web (macos-arm64)","conclusion":"failure","runner_name":"GitHub Actions 1","steps":[{"name":"make","conclusion":"failure"}]}]}
EOF
: > "$dir/f/refused"
printf '502\n503\n' > "$dir/f/run.answers"
printf '500\n' > "$dir/f/jobs.answers"
run_case
check "a run and a job list answered 5xx are read again, and the run is re-run" has "$log" "run rerun 42 --repo o/r --failed"
check "each refusal is one line of the log" has "$out" "HTTP 503"
printf '502\n' > "$dir/f/rerun.answers"
run_case
check "a re-run answered 5xx is asked for again" has "$log" "run rerun 42 --repo o/r --failed"

# GitHub can take a re-run and still answer 5xx: the run then has a new attempt
printf '{"conclusion":"","run_attempt":2}' > "$dir/f/rerun.taken"
printf '502\n' > "$dir/f/rerun.answers"
run_case
check "a re-run GitHub took although it answered 5xx is not asked for twice" lacks "$log" "rerun"
check "and the message says so" has "$out" "GitHub took the re-run"
rm "$dir/f/rerun.taken"
set_run failure 1

# failing <answers of the run's read>: the script fails, and says why
failing() {
  : > "$dir/log"; : > "$dir/f/refused"
  printf '%s\n' "$1" > "$dir/f/run.answers"
  code=0
  out=$(GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" RETRY_GITHUB_LIMIT="$2" bash "$here/retry_run.sh" o/r 42 2>&1) || code=$?
  rm -f "$dir/f/run.answers"
  [ "$code" != 0 ]
}
check "a 4xx fails the step" failing "always 404" 20
check "and is not tried again" [ "$(times run)" = 1 ]
check "and its message is kept" has "$out" "HTTP 404"
check "a 5xx that stays fails the step at the bound" failing "always 502" 0.5
check "after more than one try" [ "$(times run)" -gt 1 ]
check "and the last answer is kept" has "$out" "HTTP 502"
check "and nothing reruns" lacks "$(cat "$dir/log")" "rerun"

# bad input is refused
refused() { ! GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/retry_run.sh" "$1" "$2" >/dev/null 2>&1; }
check "a bad repo is refused" refused "o/r;x" 42
check "a bad run id is refused" refused o/r 4x2

# a draw that found no runner it asks for may draw again on a later attempt
echo '[{"annotation_level":"failure","message":"hardware: the row asks maker=amd; 6 draws found a, b, c, d, e, f. Run this job again for another draw"}]' > "$dir/f/ann5010"
echo '[{"annotation_level":"failure","message":"Process completed with exit code 1."}]' > "$dir/f/ann5011"
cat > "$dir/f/jobs" <<'EOF'
{"jobs":[
 {"database_id":5010,"name":"pkg: Unit [draw 6 of 6]","conclusion":"failure","runner_name":"GitHub Actions 1","steps":[{"name":"row","conclusion":"failure"}]},
 {"database_id":5011,"name":"pkg: Web (ubuntu-x64)","conclusion":"failure","runner_name":"GitHub Actions 2","steps":[{"name":"make","conclusion":"failure"}]}]}
EOF
set_run failure 2
run_case
check "a later attempt re-runs the draw that found nothing fit" has "$log" "run rerun 42 --repo o/r --job 5010"
check "and no other failed job" lacks "$log" "--job 5011"

echo "retry_run_test: all cases pass"
