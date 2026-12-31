#!/usr/bin/env bash
# Tests: tool/ci/reconcile_test_json.sh
# The reports of fixtures/test-reports are real ones of `dart test` (test 1.34.0), and
# the ones cut here are cut from them. In `cut` and `cut_one_file` the connection to the
# test program is lost in the middle of a test, as when a phone's debug service is ended;
# their .console.txt is what the console said of the same run. `phone_cut` is the report of
# a hosted row (macOS x64, an Android emulator) that came out green with six tests cut
# off: its watchdog ended the debug service 65 seconds into the first UI test. Covers:
#   green      a whole run, a skipped test, a flaky one, a suite a filter left empty, and
#              a report without its `done` event
#   cut off    tests that got a tick on the console and never ran are red, by their whole
#              names; a run that ends between two tests, between two suites, in a
#              test, before the suites are counted or in a line is red
#   failed     a failed test, one that failed after it had finished, a failed tearDownAll
#   reports    several reports, one missing, one red; an empty one, one with no test, one
#              with two runs, and no argument
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
real="$here/fixtures/test-reports"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
says() { grep -F -- "$1" "$dir/out" > /dev/null || fail "the output lacks '$1': $(cat "$dir/out")"; }
# judge <expected exit> <report>...
judge() {
  local want="$1" got=0
  shift
  bash "$here/reconcile_test_json.sh" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || fail "exit $got, expected $want, for: $* ($(cat "$dir/out"))"
}
# first <lines> <report>: a report that ends after so many lines.
first() { sed -n "1,$1p" "$real/$2.jsonl" > "$dir/cut.jsonl"; }

judge 0 "$real/whole.jsonl"
says "🎉 7 tests passed or were skipped"
judge 0 "$real/flaky.jsonl"
judge 0 "$real/filtered.jsonl"
grep -v '"type":"done"' "$real/whole.jsonl" > "$dir/no-done.jsonl"
judge 0 "$dir/no-done.jsonl"
says "done=absent"
ok "a whole run is green, with a skipped and a flaky test, a suite that a filter left empty, and without its done event"

# The console ticked these, and one of them never began.
for test in "is slow" "writes"; do
  grep -Fx "✅ $test" "$real/cut_one_file.console.txt" > /dev/null || fail "the fixture's console has no tick for '$test'"
done
grep -F "🎉 1 test passed." "$real/cut_one_file.console.txt" > /dev/null || fail "the fixture's console does not end well"
judge 1 "$real/cut_one_file.jsonl"
says "3 cut off, with no result of their own"
says "is slow"
says "writes"
says "(tearDownAll)"
judge 1 "$real/cut.jsonl"
says 'on the "file system" is slow'
says 'on the "file system" writes "twice"'
says 'on the "file system" (tearDownAll)'
for test in "UI: app boots and detects an I/O mode" "UI: cancel-before-start demo reports PdfCancelled" "UI: parallel-opens demo reports 4 docs" \
  "UI: instant-dispose demo reports a measured kill" "UI: tab navigation shows each surface"; do
  grep -Fx "✅ $test" "$real/phone_cut.console.txt" > /dev/null || fail "the phone's console has no tick for '$test'"
done
judge 1 "$real/phone_cut.jsonl"
says "6 cut off, with no result of their own"
says "UI: app boots and detects an I/O mode"
says "UI: tab navigation shows each surface"
ok "a test that was cut off, or never ran, is red whatever the console ticked, and named whole"

# The same report, cut where no test is open: after `reads` of a_test, and between the suites.
lines="$(grep -n '"type":"suite"' "$real/whole.jsonl" | sed -n 2p | cut -d: -f1)"
first $((lines - 1)) whole
judge 1 "$dir/cut.jsonl"
says "1 of the 2 suites never began"
last="$(grep -n '"type":"testDone"' "$real/cut_one_file.jsonl" | sed -n 2p | cut -d: -f1)"
first "$last" cut_one_file
grep -F '"result":"success"' <(sed -n "${last}p" "$dir/cut.jsonl") > /dev/null || fail "the cut is not after a test that passed"
judge 1 "$dir/cut.jsonl"
says "test/c_test.dart: 1 of its 3 tests ran"
first $((last + 1)) cut_one_file
judge 1 "$dir/cut.jsonl"
says "1 started and never finished"
loaded="$(grep -n '"type":"testDone"' "$real/cut_one_file.jsonl" | sed -n 1p | cut -d: -f1)"
first "$loaded" cut_one_file
judge 1 "$dir/cut.jsonl"
says "test/c_test.dart: no test of it ran"
grep -v -e '"type":"allSuites"' -e '"type":"done"' "$real/whole.jsonl" > "$dir/uncounted.jsonl"
judge 1 "$dir/uncounted.jsonl"
says "before it says how many suites"
ok "a run that ends between two suites, between two tests, in a test, or before a suite's first is red"

{ cat "$dir/no-done.jsonl"; printf '{"success":true,"ty'; } > "$dir/broken.jsonl"
judge 3 "$dir/broken.jsonl"
says "cannot be read"
sed 's/"testID"/"testId"/' "$real/whole.jsonl" > "$dir/drift.jsonl"
judge 3 "$dir/drift.jsonl"
cat "$real/whole.jsonl" "$real/whole.jsonl" > "$dir/twice.jsonl"
judge 3 "$dir/twice.jsonl"
says "holds 2 runs"
ok "a broken line, another format and two runs in one file are red"

judge 1 "$real/fail.jsonl"
says "1 failed:"
says 'on the "file system" is slow'
grep -F '"result":"success"' "$real/late.jsonl" > /dev/null
judge 1 "$real/late.jsonl"
says "1 failed after they had finished:"
says "ends too soon"
grep -v '"type":"done"' "$real/late.jsonl" > "$dir/late.jsonl"
judge 1 "$dir/late.jsonl"
sed 's/{"success":true,"type":"done"/{"success":null,"type":"done"/' "$real/whole.jsonl" > "$dir/closed.jsonl"
judge 1 "$dir/closed.jsonl"
says "did not end well"
ok "a failed test, one that failed after it had finished, and a run that was closed early are red"

judge 0 "$real/whole.jsonl" "$real/flaky.jsonl"
judge 1 "$real/whole.jsonl" "$real/fail.jsonl" "$real/flaky.jsonl"
says "🎉 1 tests passed or were skipped"
judge 2 "$real/whole.jsonl" "$dir/missing.jsonl"
says "$dir/missing.jsonl"
: > "$dir/empty.jsonl"
judge 2 "$dir/empty.jsonl"
says "is empty"
printf '%s\n' '{"type":"start"}' '{"type":"allSuites","count":0}' '{"type":"done","success":true}' > "$dir/none.jsonl"
judge 2 "$dir/none.jsonl"
says "holds no test that ran"
judge 2
ok "each of several reports is judged, and one that is missing, red, empty or without a test fails the run"

echo "reconcile_test_json_test: all cases pass"
