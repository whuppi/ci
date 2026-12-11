#!/usr/bin/env bash
# Proves paths_touched.sh offline.
#
# The decision: a check runs when one of its path sets is among the touched
# ones. Covers: the only set touched; the second of two sets touched; none
# touched; a set whose name only begins like a touched one; no sets at all;
# sets that are not a JSON array fail.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# decide <sets json> <wanted words>: sets $status and $got.
decide() {
  : > "$dir/result"
  status=0
  PATHS_TOUCHED_SETS="$1" PATHS_TOUCHED_WANTED="$2" RESULT_FILE="$dir/result" bash "$here/paths_touched.sh" > "$dir/out" 2> "$dir/err" || status=$?
  got="$(cat "$dir/result")"
}

decide '["firefox","chrome"]' 'firefox'
[ "$status" = 0 ] && [ "$got" = "touched=true" ] || fail "the only set touched gave '$got' (exit $status)"
decide '["linux-vm"]' 'firefox linux-vm'
[ "$got" = "touched=true" ] || fail "the second of two sets touched gave '$got'"
ok "a check runs when one of its sets was touched"

decide '["chrome"]' 'firefox linux-vm'
[ "$status" = 0 ] && [ "$got" = "touched=false" ] || fail "no set touched gave '$got' (exit $status)"
decide '["firefox-floor"]' 'firefox'
[ "$got" = "touched=false" ] || fail "a set that only begins like a touched one gave '$got'"
decide '[]' 'firefox'
[ "$got" = "touched=false" ] || fail "no touched sets gave '$got'"
ok "a check does not run when none of its sets was touched, and a name is matched whole"

decide 'firefox' 'firefox'
[ "$status" = 1 ] || fail "sets that are not JSON exited $status, expected 1"
grep -F "::error::paths-touched: the touched sets are not a JSON array of text" "$dir/err" > /dev/null || fail "no message: $(cat "$dir/err")"
ok "sets that are not a JSON array of text fail"

echo "paths_touched_test: all cases pass"
