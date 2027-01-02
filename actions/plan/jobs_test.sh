#!/usr/bin/env bash
# Tests of jobs.sh: run it against a fixture plan table with fixed inputs and
# compare the printed JSON array and the exit code. Covers: the classes pick
# the rows jobs; a test label's class adds its jobs; no class lists no job; a
# fork pull request drops the jobs that write, a pull request inside the
# repository and every other event keep them; a deleted fork is a fork; a
# table or classes answer that is wrong exits 1. Offline; needs jq.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

cat > "$dir/table.json" <<'EOF'
{"jobs": [
  {"id": "rows-base", "class": "base", "runners": {"macos-15": 2, "ubuntu-24.04": 11}, "grant": [], "stage": null, "waits_for": [], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-base-packages-write", "class": "base", "grant": ["packages: write"], "stage": null, "waits_for": [], "same_repository": true, "one_at_a_time": false},
  {"id": "rows-base-unread-keep", "class": "base", "runners": {"ubuntu-24.04": 3}, "unread": "keep", "grant": [], "stage": null, "waits_for": [], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-portability", "class": "portability", "grant": [], "stage": null, "waits_for": [], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-pairwise", "class": "pairwise", "runners": {"macos-15": 4}, "grant": [], "stage": null, "waits_for": ["rows-base"], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-pairwise-packages-write", "class": "pairwise", "grant": ["packages: write"], "stage": null, "waits_for": ["rows-base"], "same_repository": true, "one_at_a_time": false},
  {"id": "rows-floor-key", "class": "floor", "needs_key": true, "grant": [], "stage": null, "waits_for": [], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-floor", "class": "floor", "needs_key": false, "grant": [], "stage": null, "waits_for": [], "same_repository": false, "one_at_a_time": false}
]}
EOF

# check <name> <expected JSON, or error> VAR=value...
check() {
  local name="$1" want="$2" out code=0
  shift 2
  out="$(env -i PATH="$PATH" TABLE="$dir/table.json" "$@" bash "$here/jobs.sh" 2>/dev/null)" || code=$?
  if [ "$want" = error ]; then
    if [ "$code" = 1 ]; then echo "ok: $name"; else echo "FAIL: $name: exit $code, expected 1" >&2; exit 1; fi
    return  # passes: an expected refusal was checked above, which exits 1 when it differs
  fi
  if [ "$code" = 0 ] && [ "$out" = "$want" ]; then echo "ok: $name"
  else echo "FAIL: $name: exit $code, got \"$out\", expected \"$want\"" >&2; exit 1; fi
}

check "a run with the image key takes the jobs whose rows need it" \
  '["rows-floor","rows-floor-key"]' CLASSES='["floor"]' HOLDS_KEY=true EVENT=push
check "a run without the key drops them and keeps the others" \
  '["rows-floor"]' CLASSES='["floor"]' EVENT=push
check "a key that is said to be false or anything but true is no key" \
  '["rows-floor"]' CLASSES='["floor"]' HOLDS_KEY=false EVENT=push

pr_same=(EVENT=pull_request REPOSITORY=whuppi/ci HEAD_REPO=whuppi/ci)
pr_fork=(EVENT=pull_request REPOSITORY=whuppi/ci HEAD_REPO=someone/ci)
check "a pull request of this repository with rows that need the key and no key is red" \
  error CLASSES='["floor"]' "${pr_same[@]}" ACTOR=ann
check "a run that Dependabot started, which holds no key, leaves them out instead" \
  '["rows-floor"]' CLASSES='["floor"]' "${pr_same[@]}" ACTOR='dependabot[bot]'
check "and with the key it runs them" \
  '["rows-floor","rows-floor-key"]' CLASSES='["floor"]' "${pr_same[@]}" HOLDS_KEY=true

check "a plain run with base and portability takes their jobs, sorted" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-portability"]' \
  CLASSES='["base","portability"]' EVENT=schedule REPOSITORY=whuppi/ci HEAD_REPO=whuppi/ci
check "a test label's class adds its jobs" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-pairwise","rows-pairwise-packages-write","rows-portability"]' \
  CLASSES='["base","portability","pairwise"]' "${pr_same[@]}"
check "no class lists no job" \
  '[]' CLASSES='[]' "${pr_same[@]}"
check "a pull request of unread files alone takes the jobs whose rows keep them, and no other" \
  '["rows-base-unread-keep"]' CLASSES='["base","portability"]' UNREAD_ONLY=true "${pr_same[@]}"
check "and so does one from a fork, whose rows read the same files" \
  '["rows-base-unread-keep"]' CLASSES='["base","portability"]' UNREAD_ONLY=true "${pr_fork[@]}"
check "a table that names no unread, of a repository that has not written its files again, lists none" \
  '[]' CLASSES='["portability","pairwise"]' UNREAD_ONLY=true "${pr_same[@]}"
check "an unread flag that is neither true nor false is an error" error \
  CLASSES='["base"]' UNREAD_ONLY=maybe EVENT=push
check "a fork pull request drops the jobs that write" \
  '["rows-base","rows-base-unread-keep","rows-portability"]' CLASSES='["base","portability"]' "${pr_fork[@]}"
check "a fork pull request drops the writing jobs of every class it takes, not the others" \
  '["rows-base","rows-base-unread-keep","rows-pairwise","rows-portability"]' CLASSES='["base","portability","pairwise"]' "${pr_fork[@]}"
check "a pull request inside the repository keeps the jobs that write" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-portability"]' CLASSES='["base","portability"]' "${pr_same[@]}"
check "a deleted fork (an empty head repository) is a fork" \
  '["rows-base","rows-base-unread-keep","rows-portability"]' CLASSES='["base","portability"]' EVENT=pull_request REPOSITORY=whuppi/ci HEAD_REPO=
check "a fork never drops anything on a push" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-portability"]' CLASSES='["base","portability"]' EVENT=push REPOSITORY=whuppi/ci HEAD_REPO=someone/ci
check "a manual run takes every class, the writing jobs too" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-pairwise","rows-pairwise-packages-write","rows-portability"]' \
  CLASSES='["base","portability","pairwise","ahead","sample"]' EVENT=workflow_dispatch REPOSITORY=whuppi/ci
check "a class the table never names adds no job" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep"]' CLASSES='["base","sample"]' EVENT=push
# through <name> <expected JSON> VAR=value...: the classes the event takes
# (classes.sh, as the action runs it first), then the jobs of those classes.
through() {
  local name="$1" want="$2" classes
  shift 2
  classes="$(env -i PATH="$PATH" PLAN_STARTS_RELEASE=true "$@" bash "$here/classes.sh")"
  check "$name" "$want" CLASSES="$classes" "$@"
}
through "a weekly schedule takes base and portability's jobs" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-portability"]' \
  EVENT=schedule SCHEDULE="17 4 * * 1" REPOSITORY=whuppi/ci HEAD_REPO=whuppi/ci
through "a monthly schedule takes every class's jobs" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-pairwise","rows-pairwise-packages-write","rows-portability"]' \
  EVENT=schedule SCHEDULE="17 3 1 * *" REPOSITORY=whuppi/ci HEAD_REPO=whuppi/ci
through "a manual run takes every class's jobs" \
  '["rows-base","rows-base-packages-write","rows-base-unread-keep","rows-pairwise","rows-pairwise-packages-write","rows-portability"]' \
  EVENT=workflow_dispatch REPOSITORY=whuppi/ci HEAD_REPO=whuppi/ci
through "a fork pull request with the pairwise label drops only the writing jobs" \
  '["rows-base","rows-base-unread-keep","rows-pairwise","rows-portability"]' \
  EVENT=pull_request BASE_REF=dev LABELS='["test-pairwise"]' REPOSITORY=whuppi/ci HEAD_REPO=someone/ci
check "a classes answer that is not a JSON array of text is an error" error \
  CLASSES='not json' EVENT=push
check "a classes answer with a number is an error" error \
  CLASSES='["base",1]' EVENT=push

# The cost of a release is seen before it is paid: one notice.
said="$(env -i PATH="$PATH" TABLE="$dir/table.json" RELEASE=2.1.0-dev.0 CLASSES='["base","portability","pairwise"]' "${pr_fork[@]}" bash "$here/jobs.sh" 2>&1 >/dev/null)"
want="::notice::plan: the merge of this pull request starts the release of 2.1.0-dev.0, so it takes every class, 20 jobs: base 16 (macos-15 2, ubuntu-24.04 14), pairwise 4 (macos-15 4)"
[ "$said" = "$want" ] || { echo "FAIL: the notice of a release is: $said" >&2; exit 1; }
echo "ok: a release says its version and its jobs for each class and runner label, those a fork drops left out"
said="$(env -i PATH="$PATH" TABLE="$dir/table.json" CLASSES='["base"]' "${pr_same[@]}" bash "$here/jobs.sh" 2>&1 >/dev/null)"
[ -z "$said" ] || { echo "FAIL: a run that starts no release said: $said" >&2; exit 1; }
echo "ok: a run that starts no release says nothing"

# --- the strangers' road ------------------------------------------------------
target=(EVENT=pull_request_target REPOSITORY=whuppi/ci STRANGERS=true)
check "the strangers' workflow takes the rows that need the key, of every class, for a fork" \
  '["rows-floor-key"]' CLASSES='["base"]' "${target[@]}" HEAD_REPO=someone/ci HOLDS_KEY=true
check "none for a pull request of Dependabot: its branch is this repository's" \
  '[]' CLASSES='["base"]' "${target[@]}" HEAD_REPO=whuppi/ci ACTOR='dependabot[bot]' HOLDS_KEY=true
check "none for a pull request of this repository, whose own run held the key" \
  '[]' CLASSES='["base"]' "${target[@]}" HEAD_REPO=whuppi/ci ACTOR=ann HOLDS_KEY=true
check "the plan of a stranger's run holds no key, and takes the rows all the same" \
  '["rows-floor-key"]' CLASSES='["base"]' "${target[@]}" HEAD_REPO=someone/ci
check "an STRANGERS that is neither true nor false is refused" error CLASSES='[]' STRANGERS=yes
left="$(env -i PATH="$PATH" TABLE="$dir/table.json" CLASSES='["floor"]' "${pr_fork[@]}" bash "$here/jobs.sh" 2>&1 >/dev/null)"
case "$left" in
  *"0 rows"*) echo "FAIL: $left" >&2; exit 1 ;;
  *) echo "ok: a run without the key names no rows that the table counts none of" ;;
esac
printf '%s' '{"jobs":[{"id":"rows-base-needs-key","class":"base","needs_key":true,"runners":{"macos-15-intel":2},"grant":[],"waits_for":[],"same_repository":false}]}' > "$dir/keyed.json"
left="$(env -i PATH="$PATH" TABLE="$dir/keyed.json" CLASSES='["base"]' "${pr_fork[@]}" bash "$here/jobs.sh" 2>&1 >/dev/null)"
case "$left" in
  *"2 rows need the image key"*"strangers' workflow"*"never on a hosted Mac"*) echo "ok: a fork's own run says which rows it leaves out and where they run" ;;
  *) echo "FAIL: the notice of a fork's own run: $left" >&2; exit 1 ;;
esac
# A drawn row is a chain in the checks and one undrawn job in the strangers' workflow.
cat > "$dir/drawn.json" <<'EOF'
{"jobs": [
  {"id": "d-1", "class": "base", "unread": "drop", "runners": {"ubuntu-24.04": 1}, "grant": [], "waits_for": [], "same_repository": false, "needs_key": true, "draw": {"chain": "d-1", "k": 1, "of": 2}},
  {"id": "d-2", "class": "base", "unread": "drop", "runners": {}, "grant": [], "waits_for": ["d-1"], "same_repository": false, "needs_key": true, "draw": {"chain": "d-1", "k": 2, "of": 2}},
  {"id": "rows-base-needs-key", "class": "base", "unread": "drop", "runners": {"ubuntu-24.04": 1}, "grant": [], "waits_for": [], "same_repository": false, "needs_key": true, "strangers_only": true}
]}
EOF
took() { env TABLE="$dir/drawn.json" CLASSES='["base"]' REPOSITORY=o/r ACTOR=a "$@" bash "$here/jobs.sh" 2>/dev/null; }
out="$(took EVENT=pull_request HEAD_REPO=o/r HOLDS_KEY=true)"
[ "$out" = '["d-1","d-2"]' ] || { echo "FAIL: an own run takes the draws and no job of the strangers' alone: $out" >&2; exit 1; }
echo "ok: an own run takes the draws and no job of the strangers' alone"
out="$(took EVENT=pull_request_target HEAD_REPO=f/r STRANGERS=true HOLDS_KEY=true)"
[ "$out" = '["rows-base-needs-key"]' ] || { echo "FAIL: the strangers' workflow takes its undrawn job and no draw: $out" >&2; exit 1; }
echo "ok: the strangers' workflow takes its undrawn job and no draw"

# A draft's strangers' run takes nothing, although the strangers' road takes every class.
out="$(took EVENT=pull_request_target HEAD_REPO=f/r STRANGERS=true HOLDS_KEY=true DRAFT=true)"
[ "$out" = '[]' ] || { echo "FAIL: a draft on the strangers' road takes a row: $out" >&2; exit 1; }
echo "ok: a draft on the strangers' road takes no row"
out="$(env TABLE="$dir/drawn.json" CLASSES='[]' REPOSITORY=o/r ACTOR=a EVENT=pull_request HEAD_REPO=o/r HOLDS_KEY=false DRAFT=true bash "$here/jobs.sh" 2>&1)"
[ "$out" = '[]' ] || { echo "FAIL: a draft with no key is not a plain empty list: $out" >&2; exit 1; }
echo "ok: a draft with no key takes nothing and is not red for the key"

echo "jobs_test: all cases pass"
