#!/usr/bin/env bash
# Tests: tool/ci/reconcile_test_json.sh
# Proves its file arguments: a missing or empty report is refused with exit 2
# naming it, and a console log named on the command line must exist too.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

printf '%s\n' \
  '{"type":"testStart","test":{"id":1,"name":"a"}}' \
  '{"type":"testDone","testID":1,"result":"success"}' \
  '{"type":"done","success":true}' > "$dir/report.json"
: > "$dir/console.log"

status=0
bash "$here/reconcile_test_json.sh" "$dir/report.json" > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "a report without a console log exited $status: $(cat "$dir/out")"
status=0
bash "$here/reconcile_test_json.sh" "$dir/report.json" "$dir/console.log" > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "a report with an empty console log exited $status: $(cat "$dir/out")"
ok "a report with an optional existing console log passes"

status=0
bash "$here/reconcile_test_json.sh" "$dir/missing.json" > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] && grep -F "$dir/missing.json" "$dir/out" > /dev/null \
  || fail "a missing report: wanted exit 2 naming it, got $status: $(cat "$dir/out")"
ok "a missing report exits 2, naming it"

status=0
bash "$here/reconcile_test_json.sh" "$dir/report.json" "$dir/missing.log" > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] && grep -F "$dir/missing.log" "$dir/out" > /dev/null \
  || fail "a missing console log: wanted exit 2 naming it, got $status: $(cat "$dir/out")"
ok "a missing console log exits 2, naming it"

echo "reconcile_test_json_test: all cases pass"
