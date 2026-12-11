#!/usr/bin/env bash
# Tests of classes.sh: run it with fixed inputs and compare the printed
# classes and the exit code. Offline; needs jq.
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

all="base portability pair-wise ahead"

# One case per line of the rule.
check "requested: exactly those" "base ahead" EVENT=schedule INPUTS_CLASSES="base ahead"
check "requested: one class" "pair-wise" EVENT=push INPUTS_CLASSES=pair-wise
check "requested: order and repeats are normalised" "base portability" EVENT=push INPUTS_CLASSES="portability base portability"
check "requested: wide spacing" "base ahead" EVENT=push INPUTS_CLASSES="  base   ahead "
check "requested: labels do not add" "base" EVENT=pull_request BASE_REF=dev LABELS='["rows-all"]' INPUTS_CLASSES=base
check "schedule: all four" "$all" EVENT=schedule
check "pull request to prod: all four" "$all" EVENT=pull_request BASE_REF=prod
check "pull request to the named prod branch" "$all" EVENT=pull_request BASE_REF=release INPUTS_PROD_BRANCH=release
check "pull request to prod when prod is renamed" "base portability" EVENT=pull_request BASE_REF=prod INPUTS_PROD_BRANCH=release
check "pull request to another branch" "base portability" EVENT=pull_request BASE_REF=dev
check "push" "base portability" EVENT=push BASE_REF=prod
check "workflow_dispatch" "base portability" EVENT=workflow_dispatch
check "merge_group" "base portability" EVENT=merge_group
check "no environment at all" "base portability"

# Labels.
check "label rows-pair-wise" "base portability pair-wise" EVENT=pull_request BASE_REF=dev LABELS='["rows-pair-wise"]'
check "label rows-ahead" "base portability ahead" EVENT=pull_request BASE_REF=dev LABELS='["rows-ahead"]'
check "label rows-all" "$all" EVENT=pull_request BASE_REF=dev LABELS='["rows-all"]'
check "both labels together" "$all" EVENT=pull_request BASE_REF=dev LABELS='["rows-ahead","rows-pair-wise"]'
check "rows-all with another label" "$all" EVENT=pull_request BASE_REF=dev LABELS='["rows-all","rows-ahead"]'
check "other labels add nothing" "base portability" EVENT=pull_request BASE_REF=dev LABELS='["bug","ready-to-test"]'
check "labels on a pull request to prod add nothing twice" "$all" EVENT=pull_request BASE_REF=prod LABELS='["rows-all"]'
check "an empty array" "base portability" EVENT=pull_request BASE_REF=dev LABELS='[]'
check "empty labels" "base portability" EVENT=pull_request BASE_REF=dev LABELS=
check "a label on a push is ignored" "base portability" EVENT=push LABELS='["rows-all"]'
check "a label on a schedule changes nothing" "$all" EVENT=schedule LABELS='["rows-ahead"]'
check "a label on workflow_dispatch is ignored" "base portability" EVENT=workflow_dispatch LABELS='["rows-ahead"]'

# Errors.
check "an unknown requested class" error EVENT=push INPUTS_CLASSES="base nightly"
check "a requested class in another case" error EVENT=push INPUTS_CLASSES=Base
said "the error names the four classes" "base, portability, pair-wise and ahead" EVENT=push INPUTS_CLASSES=nightly
check "labels that are not JSON" error EVENT=pull_request LABELS='not json'
check "labels that are an object" error EVENT=pull_request LABELS='{"a":"b"}'
check "labels that are a text" error EVENT=pull_request LABELS='"rows-all"'
check "labels with a number in the array" error EVENT=pull_request LABELS='["rows-all",1]'
check "labels that are null mean no labels on a pull request" "base portability" EVENT=pull_request BASE_REF=dev LABELS=null
check "labels that are null mean no labels on a push" "base portability" EVENT=push LABELS=null
check "labels that are null mean no labels on a schedule" "$all" EVENT=schedule LABELS=null
check "bad labels are an error on a push too" error EVENT=push LABELS='[1]'
said "the labels error says what is wrong" "labels are not a JSON array of text" EVENT=pull_request LABELS='[1]'

echo "classes_test: all cases pass"