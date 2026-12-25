#!/usr/bin/env bash
# Tests: tool/web_report_check.dart
# Proves tool/web_report_check.dart offline: reports in the JSON-lines format of
# `dart test --file-reporter json:` are written as fixtures and the tool is run
# on them. Covers a row that passed with one skipped test (its counts and the
# skip reason are printed), a report checked for a browser it did not run on, a
# report where every test was skipped, a missing report file, a report with a
# failed test, and a call with one argument. Run by `make check`; DART names the
# Dart command and may hold two words, as in `fvm dart`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(dirname "$(dirname "$here")")"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
DART="${DART:-dart}"
# DART is a command line (e.g. "fvm dart"); split it once.
read -ra dart_cmd <<< "$DART"
if ! command -v "${dart_cmd[0]}" >/dev/null 2>&1; then
  echo "FAIL: cannot run web_report_check_test.sh: no Dart SDK ($DART)" >&2
  exit 1
fi

fail() { echo "FAIL: $1" >&2; exit 1; }
run() { # run <expected exit> <args>...; output in $dir/out
  local want="$1"; shift
  local got=0
  (cd "$root" && "${dart_cmd[@]}" tool/web_report_check.dart "$@") > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want ($*)"; }
}

suite() { # suite <platform>
  echo "{\"type\":\"suite\",\"suite\":{\"id\":0,\"platform\":\"$1\",\"path\":\"test/a_test.dart\"},\"time\":1}"
}
start() { # start <id> <skip true|false> <reason or empty>
  local reason="null"
  [ -z "$3" ] || reason="\"$3\""
  echo "{\"type\":\"testStart\",\"test\":{\"id\":$1,\"name\":\"t$1\",\"suiteID\":0,\"groupIDs\":[],\"metadata\":{\"skip\":$2,\"skipReason\":$reason}},\"time\":2}"
}
done_() { # done_ <id> <result> <skipped true|false>
  echo "{\"type\":\"testDone\",\"testID\":$1,\"result\":\"$2\",\"skipped\":$3,\"hidden\":false,\"time\":3}"
}

# 1. Two passed, one skipped with a reason, checked on the browser it ran on.
{
  suite firefox
  start 1 false ""; done_ 1 success false
  start 2 false ""; done_ 2 success false
  start 3 true "needs a canvas"; done_ 3 success true
} > "$dir/ok.json"
run 0 "$dir/ok.json" firefox
grep -qx 'firefox: 2 passed, 0 failed, 1 skipped' "$dir/out" || fail "ok: the count line is missing"
grep -qx '  skipped 1: needs a canvas' "$dir/out" || fail "ok: the skip reason is missing"
echo "ok: a passed row prints its counts and the skip reason"

# 2. The same report for another browser.
run 1 "$dir/ok.json" safari
grep -q 'the suites ran on firefox, and this row is for safari' "$dir/out" || fail "wrong browser: the reason is missing"
echo "ok: a report from another browser fails"

# 3. Every test skipped.
{
  suite firefox
  start 1 true "no support"; done_ 1 success true
  start 2 true "no support"; done_ 2 success true
} > "$dir/skipped.json"
run 1 "$dir/skipped.json" firefox
grep -q 'no test ran and passed in firefox' "$dir/out" || fail "all skipped: the reason is missing"
echo "ok: a row where every test was skipped fails"

# 4. No report file.
run 1 "$dir/missing.json" firefox
grep -q 'no report at' "$dir/out" || fail "no file: the reason is missing"
echo "ok: a missing report fails"

# 5. One failed test beside a passed one.
{
  suite firefox
  start 1 false ""; done_ 1 success false
  start 2 false ""; done_ 2 failure false
} > "$dir/failed.json"
run 1 "$dir/failed.json" firefox
grep -q '1 test(s) failed in firefox' "$dir/out" || fail "failed: the reason is missing"
echo "ok: a row with a failed test fails"

# 6. One argument only.
run 2 "$dir/ok.json"
grep -q 'usage: web_report_check.dart' "$dir/out" || fail "usage: the usage line is missing"
echo "ok: one argument is a usage error"

echo "web_report_check_test: all cases pass"
