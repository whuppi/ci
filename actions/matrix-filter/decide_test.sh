#!/usr/bin/env bash
# Tests of decide.sh: run it with fixed inputs and compare the `match` line
# and the exit code.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fail=0
# check <name> <expected match, or "error"> VAR=value...
check() {
  local name="$1" want="$2" out code=0
  shift 2
  out="$(env -i PATH="$PATH" GITHUB_OUTPUT=/dev/stdout "$@" bash "$here/decide.sh" 2>/dev/null)" || code=$?
  if [ "$want" = error ]; then
    if [ "$code" = 1 ]; then echo "ok   $name"; else echo "FAIL $name: exit $code, expected 1"; fail=1; fi
    return
  fi
  local got
  got="$(printf '%s\n' "$out" | sed -n 's/^match=//p')"
  if [ "$code" = 0 ] && [ "$got" = "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: exit $code, match=$got, expected $want"; fail=1; fi
}
# said <name> <expected text> VAR=value...: the output holds the text.
said() {
  local name="$1" text="$2" out
  shift 2
  out="$(env -i PATH="$PATH" GITHUB_OUTPUT=/dev/stdout "$@" bash "$here/decide.sh" 2>&1 || true)"
  if grep -qF -- "$text" <<< "$out"; then echo "ok   $name"; else echo "FAIL $name: no \"$text\" in: $out"; fail=1; fi
}

# The old inputs alone give the old answers.
check "old: a base row, filter all" true NAME=android FILTER=all PORTABILITY=true ROW_PORTABILITY=false
check "old: an empty filter" true NAME=android FILTER= PORTABILITY=true ROW_PORTABILITY=false
check "old: a substring of the name" true NAME="Android API 30" FILTER=android PORTABILITY=true ROW_PORTABILITY=false
check "old: the filter ignores case" true NAME="Android" FILTER=ANDROID PORTABILITY=true ROW_PORTABILITY=false
check "old: a name without the filter" false NAME=web FILTER=android PORTABILITY=true ROW_PORTABILITY=false
check "old: a portability row with the toggle on" true NAME=web FILTER=all PORTABILITY=true ROW_PORTABILITY=true
check "old: a portability row with the toggle off" false NAME=web FILTER=all PORTABILITY=false ROW_PORTABILITY=true
check "old: a base row with the toggle off" true NAME=web FILTER=all PORTABILITY=false ROW_PORTABILITY=false
check "old: no inputs at all" true NAME=web

# A row's class.
check "class base is in the default classes" true NAME=x ROW_CLASS=base
check "class portability is in the default classes" true NAME=x ROW_CLASS=portability PORTABILITY=true
check "class pair-wise is not in the default classes" false NAME=x ROW_CLASS=pair-wise
check "class ahead is not in the default classes" false NAME=x ROW_CLASS=ahead
check "pair-wise runs when the run includes it" true NAME=x ROW_CLASS=pair-wise CLASSES="base pair-wise"
check "ahead runs when the run includes it" true NAME=x ROW_CLASS=ahead CLASSES="ahead"
check "base is skipped when the run leaves it out" false NAME=x ROW_CLASS=base CLASSES="pair-wise ahead"
check "classes may be separated by several spaces" true NAME=x ROW_CLASS=ahead CLASSES="base   ahead"
check "an explicit class wins over row-portability" true NAME=x ROW_CLASS=base ROW_PORTABILITY=true PORTABILITY=false
check "portability is dropped when the toggle is off" false NAME=x ROW_CLASS=portability PORTABILITY=false CLASSES="base portability"
check "portability stays when the toggle is on" true NAME=x ROW_CLASS=portability PORTABILITY=true CLASSES="base portability"
check "a missing toggle drops portability" false NAME=x ROW_CLASS=portability CLASSES="base portability"
check "the toggle does not touch other classes" true NAME=x ROW_CLASS=pair-wise PORTABILITY=false CLASSES="portability pair-wise"
check "an empty class from a portability row is portability" false NAME=x ROW_CLASS= ROW_PORTABILITY=true PORTABILITY=true CLASSES="base"
check "an empty class from a plain row is base" false NAME=x ROW_CLASS= CLASSES="portability"

# Unknown classes.
check "an unknown class is an error" error NAME=x ROW_CLASS=nightly
check "a class in another case is unknown" error NAME=x ROW_CLASS=Base
said "the error names the four classes" "base, portability, pair-wise and ahead" NAME=x ROW_CLASS=nightly
said "a skipped row says why" "Skipped: class ahead is not in this run (base portability)" NAME=x ROW_CLASS=ahead PORTABILITY=true
said "a skipped portability row says the class" "Skipped: class portability is not in this run (base)" NAME=x ROW_CLASS=portability PORTABILITY=false

# The class gate comes before the name filter; the filter is a fixed string.
check "a skipped class stays skipped even when the filter matches" false NAME=x FILTER=x ROW_CLASS=ahead
check "a filter with a dot matches a dot" true NAME="py3.12" FILTER="3.12" ROW_CLASS=base
check "a filter with a dot does not match any character" false NAME="py312" FILTER="3.12" ROW_CLASS=base
check "a filter with a star is literal" false NAME="android" FILTER="and.*" ROW_CLASS=base
check "a filter with a bracket does not fail" true NAME="a[1]" FILTER="[1]" ROW_CLASS=base
check "a filter that starts with a dash is text" true NAME="a -v b" FILTER="-v" ROW_CLASS=base

# A row as JSON wins over name, class and row-portability.
check "row: its name is what the filter reads" true ROW='{"name":"Android API 30"}' FILTER=android
check "row: its name wins over the input name" false ROW='{"name":"web"}' NAME=android FILTER=android
check "row: no name anywhere is not an error" true ROW='{}' FILTER=all
check "row: its class wins over the input class" false ROW='{"name":"x","class":"ahead"}' ROW_CLASS=base
check "row: a class the run includes runs" true ROW='{"name":"x","class":"pair-wise"}' CLASSES="base pair-wise"
check "row: an unknown class is an error" error ROW='{"name":"x","class":"nightly"}'
check "row: a boolean portability true is a portability row" false ROW='{"name":"x","portability":true}' PORTABILITY=false
check "row: a text portability true is a portability row" false ROW='{"name":"x","portability":"true"}' PORTABILITY=false
check "row: portability false wins over the input" true ROW='{"name":"x","portability":false}' ROW_PORTABILITY=true PORTABILITY=false
check "row: portability true with the toggle on runs" true ROW='{"name":"x","portability":true}' PORTABILITY=true
check "row: a row without a class keeps the input class" false ROW='{"name":"x"}' ROW_CLASS=ahead
check "row: other keys of the row are ignored" true ROW='{"name":"x","os":"linux"}'
check "row: text that is not JSON is an error" error ROW='not json'
check "row: an array is an error" error ROW='["x"]'
said "row: the error says what is wrong" "the row is not a JSON object" ROW='[1]'

exit "$fail"
