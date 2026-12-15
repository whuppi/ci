#!/usr/bin/env bash
# Proves judge.sh offline: a needed job that failed or was cancelled fails the judge and is named; a job of a taken class must succeed, a job of a class not taken must be skipped; a skipped or failed classes job fails the judge; success and skipped pass.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/judge.sh"

fail() { echo "FAIL: $1" >&2; exit 1; }

# judge <needs JSON> <classes JSON>: runs the judge; the output is in $out, the status in $code.
judge() {
  code=0
  out=$(NEEDS="$1" CLASSES="$2" bash "$script" 2>&1) || code=$?
}

judge '{"classes":{"result":"success"},"build":{"result":"success"},"test":{"result":"skipped"}}' '[]'
[ "$code" -eq 0 ] || fail "success and skipped pass, got $code: $out"

judge '{"classes":{"result":"success"}}' '[]'
[ "$code" -eq 0 ] || fail "a classes job alone passes, got $code: $out"

judge '{"build":{"result":"success"}}' '[]'
[ "$code" -eq 1 ] || fail "a gate without the classes job fails, got $code: $out"
case "$out" in *"needed job classes is missing"*) ;; *) fail "the missing classes job is not named: $out" ;; esac

judge '{"classes":{"result":"skipped"},"build":{"result":"success"}}' '[]'
[ "$code" -eq 1 ] || fail "a skipped classes job fails the judge, got $code: $out"
case "$out" in *"needed job classes is skipped"*) ;; *) fail "the skipped classes job is not named: $out" ;; esac

judge '{"classes":{"result":"failure"}}' '[]'
[ "$code" -eq 1 ] || fail "a failed classes job fails the judge, got $code: $out"

judge '{"classes":{"result":"success"},"build":{"result":"failure"},"test":{"result":"success"}}' '[]'
[ "$code" -eq 1 ] || fail "a failed job fails the judge, got $code: $out"
case "$out" in *"needed job build failed or was cancelled"*) ;; *) fail "the failed job is not named: $out" ;; esac
case "$out" in *"needed job test"*) fail "a successful job is named: $out" ;; *) ;; esac

judge '{"classes":{"result":"success"},"build":{"result":"cancelled"}}' '[]'
[ "$code" -eq 1 ] || fail "a cancelled job fails the judge, got $code: $out"

judge '{"classes":{"result":"success"},"a":{"result":"failure"},"b":{"result":"cancelled"},"c":{"result":"success"}}' '[]'
[ "$code" -eq 1 ] || fail "two bad jobs fail the judge, got $code: $out"
case "$out" in *"needed job a failed"*"needed job b failed"*) ;; *) fail "both bad jobs are not named: $out" ;; esac
case "$out" in *"needed job c"*) fail "a successful job is named: $out" ;; *) ;; esac

judge '{"classes":{"result":"success"},"rows-base":{"result":"success"}}' '["base"]'
[ "$code" -eq 0 ] || fail "a taken class that succeeded passes, got $code: $out"

judge '{"classes":{"result":"success"},"rows-base":{"result":"skipped"}}' '["base"]'
[ "$code" -eq 1 ] || fail "a skipped job of a taken class fails the judge, got $code: $out"
case "$out" in *"needed job rows-base is skipped, but its class base was taken"*) ;; *) fail "the skipped taken job is not named: $out" ;; esac

judge '{"classes":{"result":"success"},"rows-base":{"result":"failure"}}' '["base"]'
[ "$code" -eq 1 ] || fail "a failed job of a taken class fails the judge, got $code: $out"

judge '{"classes":{"result":"success"},"rows-base":{"result":"skipped"}}' '[]'
[ "$code" -eq 0 ] || fail "a skipped job of a class not taken passes, got $code: $out"

judge '{"classes":{"result":"success"},"rows-base":{"result":"success"}}' '[]'
[ "$code" -eq 1 ] || fail "a job of a class not taken that ran fails the judge, got $code: $out"
case "$out" in *"needed job rows-base is success, but its class base was not taken"*) ;; *) fail "the job that ran without its class is not named: $out" ;; esac

judge '{"classes":{"result":"success"},"rows-pair-wise-one-at-a-time":{"result":"skipped"}}' '["pair-wise"]'
[ "$code" -eq 1 ] || fail "a skipped one-at-a-time job of a taken class fails the judge, got $code: $out"
case "$out" in *"needed job rows-pair-wise-one-at-a-time is skipped, but its class pair-wise was taken"*) ;; *) fail "the one-at-a-time job is not named: $out" ;; esac

judge '{"classes":{"result":"success"},"rows-pair-wise-one-at-a-time":{"result":"success"}}' '["base"]'
[ "$code" -eq 1 ] || fail "a one-at-a-time job of a class not taken fails the judge, got $code: $out"

judge '{"classes":{"result":"success"},"rows-pair-wise":{"result":"skipped"}}' '["pair-wise-x"]'
[ "$code" -eq 0 ] || fail "a class is matched whole, got $code: $out"

judge '{"classes":{"result":"success"},"rows-base":{"result":"success"},"rows-portability":{"result":"success"},"rows-pair-wise":{"result":"skipped"}}' '["base","portability"]'
[ "$code" -eq 0 ] || fail "two taken classes that succeeded and one class not taken that was skipped pass, got $code: $out"

judge '{"classes":{"result":"success"},"rows-ahead":{"result":"failure"}}' '["ahead"]'
[ "$code" -eq 0 ] || fail "a red ahead job never fails the gate, got $code: $out"
case "$out" in *"::warning::needed job rows-ahead is failure; informs"*) ;; *) fail "the red ahead job is not warned about by name: $out" ;; esac

judge '{"classes":{"result":"success"},"rows-ahead-one-at-a-time":{"result":"cancelled"}}' '["ahead"]'
[ "$code" -eq 0 ] || fail "a cancelled one-at-a-time ahead job never fails the gate, got $code: $out"
case "$out" in *"::warning::needed job rows-ahead-one-at-a-time is cancelled"*) ;; *) fail "the cancelled ahead job is not warned about by name: $out" ;; esac

judge '{"classes":{"result":"success"},"rows-ahead":{"result":"success"}}' '["ahead"]'
[ "$code" -eq 0 ] || fail "a green ahead job passes, got $code: $out"
case "$out" in *"::warning::"*) fail "a green ahead job prints a warning: $out" ;; *) ;; esac

judge '{"classes":{"result":"success"},"rows-ahead":{"result":"failure"}}' '[]'
[ "$code" -eq 0 ] || fail "a red ahead job of a class not taken passes, got $code: $out"
case "$out" in *"::warning::"*) fail "an ahead job not taken prints a warning: $out" ;; *) ;; esac

judge '{"classes":{"result":"success"},"rows-ahead":{"result":"failure"},"build":{"result":"failure"}}' '["ahead"]'
[ "$code" -eq 1 ] || fail "a failed required job still fails beside a red ahead job, got $code: $out"
case "$out" in *"needed job build failed or was cancelled"*) ;; *) fail "the required failure is not named: $out" ;; esac
case "$(grep -v '::warning::' <<<"$out")" in *"needed job rows-ahead"*) fail "the ahead job is judged as a required job: $out" ;; *) ;; esac

echo "judge_test: all cases pass"
