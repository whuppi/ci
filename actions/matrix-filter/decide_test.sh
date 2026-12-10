#!/usr/bin/env bash
# Tests of decide.sh: run it with fixed inputs and compare the `match` line
# and the exit code.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# check <name> <expected match, or "error"> VAR=value...
check() {
  local name="$1" want="$2" out code=0
  shift 2
  out="$(env -i PATH="$PATH" RESULT_FILE=/dev/stdout "$@" bash "$here/decide.sh" 2>/dev/null)" || code=$?
  if [ "$want" = error ]; then
    if [ "$code" = 1 ]; then echo "ok: $name"; else echo "FAIL: $name: exit $code, expected 1" >&2; exit 1; fi
    return
  fi
  local got
  got="$(printf '%s\n' "$out" | sed -n 's/^match=//p')"
  if [ "$code" = 0 ] && [ "$got" = "$want" ]; then echo "ok: $name"
  else echo "FAIL: $name: exit $code, match=$got, expected $want" >&2; exit 1; fi
}
# said <name> <expected text> VAR=value...: the output holds the text.
said() {
  local name="$1" text="$2" out
  shift 2
  out="$(env -i PATH="$PATH" RESULT_FILE=/dev/stdout "$@" bash "$here/decide.sh" 2>&1 || true)"
  if grep -qF -- "$text" <<< "$out"; then echo "ok: $name"; else echo "FAIL: $name: no \"$text\" in: $out" >&2; exit 1; fi
}

# The old inputs alone give the old answers.
check "old: a base row, filter all" true INPUTS_NAME=android INPUTS_FILTER=all INPUTS_PORTABILITY=true INPUTS_ROW_PORTABILITY=false
check "old: an empty filter" true INPUTS_NAME=android INPUTS_FILTER= INPUTS_PORTABILITY=true INPUTS_ROW_PORTABILITY=false
check "old: a substring of the name" true INPUTS_NAME="Android API 30" INPUTS_FILTER=android INPUTS_PORTABILITY=true INPUTS_ROW_PORTABILITY=false
check "old: the filter ignores case" true INPUTS_NAME="Android" INPUTS_FILTER=ANDROID INPUTS_PORTABILITY=true INPUTS_ROW_PORTABILITY=false
check "old: a name without the filter" false INPUTS_NAME=web INPUTS_FILTER=android INPUTS_PORTABILITY=true INPUTS_ROW_PORTABILITY=false
check "old: a portability row with the toggle on" true INPUTS_NAME=web INPUTS_FILTER=all INPUTS_PORTABILITY=true INPUTS_ROW_PORTABILITY=true
check "old: a portability row with the toggle off" false INPUTS_NAME=web INPUTS_FILTER=all INPUTS_PORTABILITY=false INPUTS_ROW_PORTABILITY=true
check "old: a base row with the toggle off" true INPUTS_NAME=web INPUTS_FILTER=all INPUTS_PORTABILITY=false INPUTS_ROW_PORTABILITY=false
check "old: no inputs at all" true INPUTS_NAME=web

# A row's class.
check "class base is in the default classes" true INPUTS_NAME=x INPUTS_CLASS=base
check "class portability is in the default classes" true INPUTS_NAME=x INPUTS_CLASS=portability INPUTS_PORTABILITY=true
check "class pair-wise is not in the default classes" false INPUTS_NAME=x INPUTS_CLASS=pair-wise
check "class ahead is not in the default classes" false INPUTS_NAME=x INPUTS_CLASS=ahead
check "pair-wise runs when the run includes it" true INPUTS_NAME=x INPUTS_CLASS=pair-wise CLASSES="base pair-wise"
check "ahead runs when the run includes it" true INPUTS_NAME=x INPUTS_CLASS=ahead CLASSES="ahead"
check "base is skipped when the run leaves it out" false INPUTS_NAME=x INPUTS_CLASS=base CLASSES="pair-wise ahead"
check "classes may be separated by several spaces" true INPUTS_NAME=x INPUTS_CLASS=ahead CLASSES="base   ahead"
check "an explicit class wins over row-portability" true INPUTS_NAME=x INPUTS_CLASS=base INPUTS_ROW_PORTABILITY=true INPUTS_PORTABILITY=false
check "portability is dropped when the toggle is off" false INPUTS_NAME=x INPUTS_CLASS=portability INPUTS_PORTABILITY=false CLASSES="base portability"
check "portability stays when the toggle is on" true INPUTS_NAME=x INPUTS_CLASS=portability INPUTS_PORTABILITY=true CLASSES="base portability"
check "a missing toggle drops portability" false INPUTS_NAME=x INPUTS_CLASS=portability CLASSES="base portability"
check "the toggle does not touch other classes" true INPUTS_NAME=x INPUTS_CLASS=pair-wise INPUTS_PORTABILITY=false CLASSES="portability pair-wise"
check "an empty class from a portability row is portability" false INPUTS_NAME=x INPUTS_CLASS= INPUTS_ROW_PORTABILITY=true INPUTS_PORTABILITY=true CLASSES="base"
check "an empty class from a plain row is base" false INPUTS_NAME=x INPUTS_CLASS= CLASSES="portability"

# Unknown classes.
check "an unknown class is an error" error INPUTS_NAME=x INPUTS_CLASS=nightly
check "a class in another case is unknown" error INPUTS_NAME=x INPUTS_CLASS=Base
said "the error names the four classes" "base, portability, pair-wise and ahead" INPUTS_NAME=x INPUTS_CLASS=nightly
said "a skipped row says why" "Skipped: class ahead is not in this run (base portability)" INPUTS_NAME=x INPUTS_CLASS=ahead INPUTS_PORTABILITY=true
said "a skipped portability row says the class" "Skipped: class portability is not in this run (base)" INPUTS_NAME=x INPUTS_CLASS=portability INPUTS_PORTABILITY=false

# The class gate comes before the name filter; the filter is a fixed string.
check "a skipped class stays skipped even when the filter matches" false INPUTS_NAME=x INPUTS_FILTER=x INPUTS_CLASS=ahead
check "a filter with a dot matches a dot" true INPUTS_NAME="py3.12" INPUTS_FILTER="3.12" INPUTS_CLASS=base
check "a filter with a dot does not match any character" false INPUTS_NAME="py312" INPUTS_FILTER="3.12" INPUTS_CLASS=base
check "a filter with a star is literal" false INPUTS_NAME="android" INPUTS_FILTER="and.*" INPUTS_CLASS=base
check "a filter with a bracket does not fail" true INPUTS_NAME="a[1]" INPUTS_FILTER="[1]" INPUTS_CLASS=base
check "a filter that starts with a dash is text" true INPUTS_NAME="a -v b" INPUTS_FILTER="-v" INPUTS_CLASS=base

# A row as JSON wins over name, class and row-portability.
check "row: its name is what the filter reads" true INPUTS_ROW='{"name":"Android API 30"}' INPUTS_FILTER=android
check "row: its name wins over the input name" false INPUTS_ROW='{"name":"web"}' INPUTS_NAME=android INPUTS_FILTER=android
check "row: no name anywhere is not an error" true INPUTS_ROW='{}' INPUTS_FILTER=all
check "row: its class wins over the input class" false INPUTS_ROW='{"name":"x","class":"ahead"}' INPUTS_CLASS=base
check "row: a class the run includes runs" true INPUTS_ROW='{"name":"x","class":"pair-wise"}' CLASSES="base pair-wise"
check "row: an unknown class is an error" error INPUTS_ROW='{"name":"x","class":"nightly"}'
check "row: a boolean portability true is a portability row" false INPUTS_ROW='{"name":"x","portability":true}' INPUTS_PORTABILITY=false
check "row: a text portability true is a portability row" false INPUTS_ROW='{"name":"x","portability":"true"}' INPUTS_PORTABILITY=false
check "row: portability false wins over the input" true INPUTS_ROW='{"name":"x","portability":false}' INPUTS_ROW_PORTABILITY=true INPUTS_PORTABILITY=false
check "row: portability true with the toggle on runs" true INPUTS_ROW='{"name":"x","portability":true}' INPUTS_PORTABILITY=true
check "row: a row without a class keeps the input class" false INPUTS_ROW='{"name":"x"}' INPUTS_CLASS=ahead
check "row: other keys of the row are ignored" true INPUTS_ROW='{"name":"x","os":"linux"}'
check "row: text that is not JSON is an error" error INPUTS_ROW='not json'
check "row: an array is an error" error INPUTS_ROW='["x"]'
said "row: the error says what is wrong" "the row is not a JSON object" INPUTS_ROW='[1]'

echo "decide_test: all cases pass"