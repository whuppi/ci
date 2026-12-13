#!/usr/bin/env bash
# Proves judge.sh offline: a needed job that failed or was cancelled fails the judge and is named; success and skipped pass.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/judge.sh"

fail() { echo "FAIL: $1" >&2; exit 1; }

# judge <needs JSON>: runs the judge; the output is in $out, the status in $code.
judge() {
  code=0
  out=$(NEEDS="$1" bash "$script" 2>&1) || code=$?
}

judge '{"build":{"result":"success"},"test":{"result":"skipped"}}'
[ "$code" -eq 0 ] || fail "success and skipped pass, got $code: $out"

judge '{}'
[ "$code" -eq 0 ] || fail "no needed job passes, got $code: $out"

judge '{"build":{"result":"failure"},"test":{"result":"success"}}'
[ "$code" -eq 1 ] || fail "a failed job fails the judge, got $code: $out"
case "$out" in *"needed job build failed"*) ;; *) fail "the failed job is not named: $out" ;; esac

judge '{"build":{"result":"cancelled"}}'
[ "$code" -eq 1 ] || fail "a cancelled job fails the judge, got $code: $out"

judge '{"a":{"result":"failure"},"b":{"result":"cancelled"},"c":{"result":"success"}}'
[ "$code" -eq 1 ] || fail "two bad jobs fail the judge, got $code: $out"
case "$out" in *"needed job a failed"*"needed job b failed"*) ;; *) fail "both bad jobs are not named: $out" ;; esac
case "$out" in *"needed job c"*) fail "a successful job is named: $out" ;; *) ;; esac

echo "judge_test: all cases pass"
