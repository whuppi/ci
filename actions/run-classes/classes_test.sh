#!/usr/bin/env bash
# Tests of classes.sh: run it with fixed inputs and compare the printed
# JSON array and the exit code. Offline; needs jq.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# check <name> <expected classes, or "error"> VAR=value...
check() {
  local name="$1" want="$2" out code=0
  shift 2
  out="$(env -i PATH="$PATH" "$@" bash "$here/classes.sh" 2>/dev/null)" || code=$?
  if [ "$want" = error ]; then
    if [ "$code" = 1 ]; then echo "ok: $name"; else echo "FAIL: $name: exit $code, expected 1" >&2; exit 1; fi
    return
  fi
  if [ "$code" = 0 ] && [ "$out" = "$want" ]; then echo "ok: $name"
  else echo "FAIL: $name: exit $code, got \"$out\", expected \"$want\"" >&2; exit 1; fi
}
# said <name> <expected text> VAR=value...: the output holds the text.
said() {
  local name="$1" text="$2" out
  shift 2
  out="$(env -i PATH="$PATH" "$@" bash "$here/classes.sh" 2>&1 || true)"
  if grep -qF -- "$text" <<< "$out"; then echo "ok: $name"; else echo "FAIL: $name: no \"$text\" in: $out" >&2; exit 1; fi
}

all='["base","portability","pair-wise","ahead"]'
common='["base","portability"]'

# One case per line of the rule.
check "manual run: every class" "$all" EVENT=workflow_dispatch
check "weekly schedule: base and portability" "$common" EVENT=schedule SCHEDULE="17 4 * * 1"
check "weekly schedule of another weekday" "$common" EVENT=schedule SCHEDULE="0 6 * * 6"
check "monthly schedule: every class" "$all" EVENT=schedule SCHEDULE="17 3 1 * *"
check "a schedule naming a day and a weekday is monthly" "$all" EVENT=schedule SCHEDULE="0 0 1 * 1"
check "a schedule with no cron string" "$all" EVENT=schedule
check "a schedule cron the rule does not know" "$all" EVENT=schedule SCHEDULE=@daily
check "pull request to prod: every class" "$all" EVENT=pull_request BASE_REF=prod
check "pull request to the named prod branch" "$all" EVENT=pull_request BASE_REF=release INPUTS_PROD_BRANCH=release
check "pull request to prod when prod is renamed" "$common" EVENT=pull_request BASE_REF=prod INPUTS_PROD_BRANCH=release
check "pull request to another branch" "$common" EVENT=pull_request BASE_REF=dev
check "push" "$common" EVENT=push BASE_REF=prod
check "merge_group" "$common" EVENT=merge_group
check "no environment at all" "$common"

# Labels.
check "label test-pair-wise" '["base","portability","pair-wise"]' EVENT=pull_request BASE_REF=dev LABELS='["test-pair-wise"]'
check "label test-ahead" '["base","portability","ahead"]' EVENT=pull_request BASE_REF=dev LABELS='["test-ahead"]'
check "label test-all" "$all" EVENT=pull_request BASE_REF=dev LABELS='["test-all"]'
check "both labels together" "$all" EVENT=pull_request BASE_REF=dev LABELS='["test-ahead","test-pair-wise"]'
check "test-all with another label" "$all" EVENT=pull_request BASE_REF=dev LABELS='["test-all","test-ahead"]'
check "other labels add nothing" "$common" EVENT=pull_request BASE_REF=dev LABELS='["bug","test-full"]'
check "labels on a pull request to prod add nothing twice" "$all" EVENT=pull_request BASE_REF=prod LABELS='["test-all"]'
check "an empty array" "$common" EVENT=pull_request BASE_REF=dev LABELS='[]'
check "empty labels" "$common" EVENT=pull_request BASE_REF=dev LABELS=
check "a label on a push is ignored" "$common" EVENT=push LABELS='["test-all"]'
check "a label on a weekly schedule changes nothing" "$common" EVENT=schedule SCHEDULE="17 4 * * 1" LABELS='["test-ahead"]'
check "a label on a monthly schedule changes nothing" "$all" EVENT=schedule LABELS='["test-ahead"]'
check "a label on a manual run changes nothing" "$all" EVENT=workflow_dispatch LABELS='["test-pair-wise"]'

# Errors.
check "labels that are not JSON" error EVENT=pull_request LABELS='not json'
check "labels that are an object" error EVENT=pull_request LABELS='{"a":"b"}'
check "labels that are a text" error EVENT=pull_request LABELS='"test-all"'
check "labels with a number in the array" error EVENT=pull_request LABELS='["test-all",1]'
check "labels that are null mean no labels on a pull request" "$common" EVENT=pull_request BASE_REF=dev LABELS=null
check "labels that are null mean no labels on a push" "$common" EVENT=push LABELS=null
check "labels that are null mean no labels on a schedule" "$all" EVENT=schedule LABELS=null
check "bad labels are an error on a push too" error EVENT=push LABELS='[1]'
said "the labels error says what is wrong" "labels are not a JSON array of text" EVENT=pull_request LABELS='[1]'

echo "classes_test: all cases pass"
