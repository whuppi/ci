#!/usr/bin/env bash
# Tests of resolve_runners.sh: run it with fixed inputs and compare the `runners` line.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
echo '{"jobs": []}' > "$work/plan.json"
export TABLE="$work/plan.json"
check() { # name, expected runners JSON, variables JSON
  local got
  got=$(INPUTS_OWN=true NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="ubuntu-24.04 macos-15 macos-15-intel windows-2025-vs2026" INPUTS_VARIABLES="$3" \
        RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>/dev/null | sed -n 's/^runners=//p')
  if [ "$got" = "$2" ]; then echo "ok: $1"; else echo "FAIL: $1" >&2; echo "  expected $2" >&2; echo "  got      $got" >&2; exit 1; fi
}
hosted='{"ubuntu-24.04":"ubuntu-24.04","macos-15":"macos-15","macos-15-intel":"macos-15-intel","windows-2025-vs2026":"windows-2025-vs2026"}'
mac='{"ubuntu-24.04":"ubuntu-24.04","macos-15":["self-hosted","macOS","vm"],"macos-15-intel":"macos-15-intel","windows-2025-vs2026":"windows-2025-vs2026"}'
beat() { printf '{"OWN_RUNNER_MACOS":%s}' "$(jq -Rs . <<<"$1")"; }
check "no variables: every label is itself" "$hosted" '{}'
check "an empty variables input: every label is itself" "$hosted" ''
check "a fresh heartbeat: macOS goes to the own machine" "$mac" "$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')"
check "a heartbeat at the age limit still counts" "$mac" "$(beat '{"seen":820,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')"
check "a heartbeat one second too old does not" "$hosted" "$(beat '{"seen":819,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')"
check "a heartbeat from the future does not" "$hosted" "$(beat '{"seen":1001,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')"
check "seen 0 means off" "$hosted" "$(beat '{"seen":0,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')"
check "no labels: not available" "$hosted" "$(beat '{"seen":900,"labels":[],"for":["macos-15"]}')"
check "a label that is not text: not available" "$hosted" "$(beat '{"seen":900,"labels":[1],"for":["macos-15"]}')"
check "text that is not JSON: not available" "$hosted" "$(beat 'on')"
check "a bare number: not available" "$hosted" "$(beat '900')"
check "a machine that names no label stands in for none" "$hosted" "$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":[]}')"
check "a heartbeat without the list of labels it stands in for: not available" "$hosted" "$(beat '{"seen":900,"labels":["x"]}')"
check "a second machine moves only the labels it names" \
  '{"ubuntu-24.04":["self-hosted","linux"],"macos-15":["self-hosted","macOS","vm"],"macos-15-intel":"macos-15-intel","windows-2025-vs2026":"windows-2025-vs2026"}' \
  "$(jq -n '{OWN_RUNNER_MAC: ({seen:900,labels:["self-hosted","macOS","vm"],for:["macos-15"]}|tojson), OWN_RUNNER_BOX: ({seen:990,labels:["self-hosted","linux"],for:["ubuntu-24.04"]}|tojson), OTHER: "x"}')"
check "two machines for one label: the newest heartbeat wins" \
  '{"ubuntu-24.04":"ubuntu-24.04","macos-15":["b"],"macos-15-intel":"macos-15-intel","windows-2025-vs2026":"windows-2025-vs2026"}' \
  "$(jq -n '{OWN_RUNNER_A: ({seen:900,labels:["a"],for:["macos-15"]}|tojson), OWN_RUNNER_B: ({seen:950,labels:["b"],for:["macos-15"]}|tojson)}')"
# --- pairs of a label and a machine --------------------------------
cat > "$work/places.json" <<'JSON'
{"machines": {"mac-15": {"host": "ubuntu-26.04", "secret": false}, "mac-15-intel": {"host": "ubuntu-24.04", "secret": true}}}
JSON
echo '{"virtual_macs": true, "jobs": []}' > "$work/on.json"
echo '{"virtual_macs": false, "jobs": []}' > "$work/off.json"
echo '{"virtual_macs": "on", "jobs": []}' > "$work/bad.json"
# The brake's read, through the curl that stands for GitHub's API: STUB_BODY is the file,
# STUB_FAIL makes every call fail; each call is counted in $work/calls.
cat > "$work/curl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_CALLS"
[ -z "${STUB_FAIL:-}" ] || exit 22
case "${!#}" in
  */commits/brake) printf '0123456789abcdef0123456789abcdef01234567' ;;
  *) printf '%s' "${STUB_BODY:-on}" ;;
esac
STUB
chmod +x "$work/curl"
# pairs <name> <expected runners, without _switch> VAR=value...: the model says on and
# there is no brake, unless a VAR says otherwise.
pairs() {
  local name="$1" want="$2" out got code=0
  shift 2
  : > "$work/calls"
  out="$(env PATH="$work:$PATH" STUB_CALLS="$work/calls" BRAKE_PAUSE=0 PLACES_FILE="$work/places.json" \
    TABLE="$work/on.json" INPUTS_BRAKE=none INPUTS_OWN=false NOW=1000 INPUTS_MAX_AGE=180 \
    INPUTS_LABELS="macos-15>mac-15 macos-15-intel>mac-15-intel macos-15" INPUTS_VARIABLES='{}' "$@" \
    RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>"$work/err")" || code=$?
  got="$(sed -n 's/^runners=//p' <<<"$out" | jq -c 'del(._switch)')"
  said="$(sed -n 's/^runners=//p' <<<"$out" | jq -r '._switch // ""')"
  if [ "$code" = 0 ] && [ "$got" = "$want" ]; then echo "ok: $name"
  else echo "FAIL: $name: exit $code: $out $(cat "$work/err")" >&2; exit 1; fi
}
# switched <text>: what the last pairs run says decided, and its notices.
switched() {
  case "$said" in *"$1"*) ;; *) echo "FAIL: the switch's sentence is '$said', not '$1'" >&2; exit 1 ;; esac
}
noted() { grep -F -- "$1" "$work/err" > /dev/null || { echo "FAIL: '$1' is not in: $(cat "$work/err")" >&2; exit 1; }; }
off='{"macos-15>mac-15":"macos-15","macos-15-intel>mac-15-intel":"macos-15-intel","macos-15":"macos-15"}'
both='{"macos-15>mac-15":"ubuntu-26.04","macos-15-intel>mac-15-intel":"ubuntu-24.04","macos-15":"macos-15"}'
free='{"macos-15>mac-15":"ubuntu-26.04","macos-15-intel>mac-15-intel":"macos-15-intel","macos-15":"macos-15"}'
pairs "the model says on, with the key: each pair is its machine's host, and a bare label beside it stays" "$both" INPUTS_HOLDS_KEY=true
switched "on by the model"
noted "machine mac-15: on by the model, the rows of macos-15 run on it"
pairs "on with no key: a machine that needs it stays on its label" "$free"
pairs "a key said to be false is no key" "$free" INPUTS_HOLDS_KEY=false
pairs "the model says off: every pair is its label, and no brake is read" "$off" TABLE="$work/off.json" INPUTS_BRAKE=whuppi/ci
switched "off by the model"
noted "machine mac-15: off, off by the model"
[ ! -s "$work/calls" ] || { echo "FAIL: the brake was read though the model says off" >&2; exit 1; }
echo "ok: an off model reads no brake"
pairs "a table without virtual_macs is off" "$off" TABLE="$work/plan.json"
pairs "a fork's run, with empty variables and no key, takes the model's true" "$free" \
  EVENT=pull_request REPO=whuppi/ci HEAD_REPO=someone/ci PR_LABELS='[]'
pairs "the variable VIRTUAL_MACS is not read" "$free" TABLE="$work/on.json" INPUTS_VARIABLES='{"VIRTUAL_MACS":"off"}'
pairs "the input of ci's manual run goes before the model" "$off" INPUTS_VIRTUAL_MACS=off
switched "off by the input virtual-macs"
pairs "and can turn an off model on" "$free" TABLE="$work/off.json" INPUTS_VIRTUAL_MACS=on
switched "on by the input virtual-macs"
pairs "the hosted label moves no row out of a virtual Mac" "$free" EVENT=pull_request PR_LABELS='["hosted-runners"]' INPUTS_HOSTED_LABEL=hosted-runners
pairs "labels that could not be read keep the machines" "$free" EVENT=pull_request LABELS_READ=false
pairs "the brake says on: the machines are used" "$free" INPUTS_BRAKE=whuppi/ci STUB_BODY=on
[ "$(wc -l < "$work/calls" | tr -d ' ')" = 2 ] || { echo "FAIL: the brake was not read once for all rows: $(cat "$work/calls")" >&2; exit 1; }
echo "ok: the brake is read once, not once a row"
pairs "the brake says off: every pair is its label" "$off" INPUTS_BRAKE=whuppi/ci STUB_BODY=$'off\nApple wrote'
switched "off by the brake of whuppi/ci at 0123456: Apple wrote"
noted "::warning::plan: virtual Macs off by the brake of whuppi/ci at 0123456: Apple wrote"
pairs "a brake that cannot be read is off" "$off" INPUTS_BRAKE=whuppi/ci STUB_FAIL=1
switched "off: the brake could not be read"
pairs "nonsense in the brake is off" "$off" INPUTS_BRAKE=whuppi/ci STUB_BODY=maybe
switched "neither on nor off"
pairs "the brake goes before the input of the manual run" "$off" INPUTS_VIRTUAL_MACS=on INPUTS_BRAKE=whuppi/ci STUB_BODY=off
# Made apart: bash 3.2 expands the braces of a quoted string inside a command substitution.
own_mac="$(jq -n '{OWN_RUNNER_MAC: ({seen:900,labels:["self-hosted","macOS","vm"],for:["macos-15"]}|tojson)}')"
pairs "an own machine goes before the table's, which is then left out of the list" \
  '{"macos-15>mac-15":["self-hosted","macOS","vm"],"macos-15-intel>mac-15-intel":"ubuntu-24.04","macos-15":["self-hosted","macOS","vm"]}' \
  INPUTS_HOLDS_KEY=true INPUTS_OWN=true INPUTS_VARIABLES="$own_mac"
noted "::notice::plan: machine mac-15: off, an own machine stands in for macos-15"
echo "ok: each machine has one notice line that says on or off and why"
# refused <name> <text> VAR=value...
refused() {
  local name="$1" text="$2" code=0
  shift 2
  env PLACES_FILE="$work/places.json" TABLE="$work/on.json" INPUTS_BRAKE=none INPUTS_OWN=false NOW=1000 INPUTS_MAX_AGE=180 \
    INPUTS_LABELS="macos-15>mac-15" INPUTS_VARIABLES='{}' "$@" \
    RESULT_FILE=/dev/null bash "$here/resolve_runners.sh" > "$work/out" 2>&1 || code=$?
  if [ "$code" = 1 ] && grep -F -- "$text" "$work/out" > /dev/null; then echo "ok: $name"; else echo "FAIL: $name: exit $code: $(cat "$work/out")" >&2; exit 1; fi
}
refused "an input that is neither on nor off is an error that names it" "the input virtual-macs is 'true'" INPUTS_VIRTUAL_MACS=true
refused "a pair with a machine the table does not list is an error" "names a machine that" INPUTS_LABELS="macos-15>mac-99"
refused "a table that is missing is an error" "the table of places" PLACES_FILE="$work/none.json"
refused "a table whose virtual_macs is not true or false is an error" "has a virtual_macs that is not true or false" TABLE="$work/bad.json"
refused "a plan table that is missing is an error" "the plan table $work/none.json is missing" TABLE="$work/none.json"

got=$(INPUTS_OWN=false NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')" \
      RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>/dev/null | sed -n 's/^runners=//p')
if [ "$got" = '{"macos-15":"macos-15"}' ]; then echo "ok: own false: a fresh heartbeat is not used"; else echo "FAIL: own false: got $got" >&2; exit 1; fi
fresh=$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')
# The listed people of the organization, and a pull request that one of them opened and pushed.
fresh=$(jq -c '. + {OWN_RUNNER_AUTHORS: "[\"ann\", \"Bob\"]"}' <<<"$fresh")
export PR_AUTHOR=ann RUN_ACTOR=ann
decide() { # name, expected, EVENT, PR_LABELS, REPO (default o/r), HEAD_REPO (default o/r), INPUTS_OWN (default empty)
  local got
  got=$(INPUTS_OWN="${7-}" EVENT="$3" PR_LABELS="$4" REPO="${5-o/r}" HEAD_REPO="${6-o/r}" INPUTS_HOSTED_LABEL=hosted-runners NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$fresh" \
        RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>/dev/null | sed -n 's/^runners=//p')
  if [ "$got" = "$2" ]; then echo "ok: $1"; else echo "FAIL: $1: got $got" >&2; exit 1; fi
}
ownjson='{"macos-15":["self-hosted","macOS","vm"]}'
hostedjson='{"macos-15":"macos-15"}'
decide "a pull request may use the own machine" '{"macos-15":["self-hosted","macOS","vm"]}' pull_request '["test-base"]'
decide "a pull request with no labels may too" '{"macos-15":["self-hosted","macOS","vm"]}' pull_request '[]'
decide "a pull request with the hosted label stays hosted" '{"macos-15":"macos-15"}' pull_request '["test-base","hosted-runners"]'
got=$(INPUTS_OWN="" EVENT=pull_request PR_LABELS='["hosted-runners"]' REPO=o/r HEAD_REPO=o/r INPUTS_HOSTED_LABEL='' NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$fresh" \
      RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>/dev/null | sed -n 's/^runners=//p')
[ "$got" = '{"macos-15":"macos-15"}' ] && echo "ok: an empty hosted-label input takes the hosted label of the table" || { echo "FAIL: an empty hosted-label input: got $got" >&2; exit 1; }
# listed <name> <expected> <author> <actor> [<value of the variable>, none: no variable]
listed() {
  local vars="$fresh"
  if [ $# -lt 5 ]; then vars=$(jq -c 'del(.OWN_RUNNER_AUTHORS)' <<<"$fresh"); else vars=$(jq -c --arg v "$5" '.OWN_RUNNER_AUTHORS = $v' <<<"$fresh"); fi
  fresh="$vars" PR_AUTHOR="$3" RUN_ACTOR="$4" decide "$1" "$2" pull_request '[]'
}
two='["ann", "Bob"]'
listed "author and actor on the list: the own machine" "$ownjson" ann Bob "$two"
listed "a login counts however its letters are written" "$ownjson" Ann bob "$two"
listed "Dependabot's pull request, from this repository too, stays hosted" "$hostedjson" 'dependabot[bot]' 'dependabot[bot]' "$two"
listed "a listed person's run of Dependabot's pull request stays hosted" "$hostedjson" 'dependabot[bot]' ann "$two"
listed "a listed author's pull request that another one pushed to stays hosted" "$hostedjson" ann mallory "$two"
listed "no author and no actor stay hosted" "$hostedjson" '' '' '["ann", ""]'
listed "no variable: nobody" "$hostedjson" ann ann
for broken in '' '[]' 'ann' '"ann"' '["ann"' '{"ann": true}' '["ann", 1]' 'null' '["ann"] ["Bob"]'; do
  listed "a variable that is '$broken': nobody" "$hostedjson" ann ann "$broken"
done
got=$(INPUTS_OWN="" EVENT=pull_request PR_LABELS='[]' REPO=o/r HEAD_REPO=o/r NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$fresh" \
      PR_AUTHOR=mallory RESULT_FILE=/dev/null bash "$here/resolve_runners.sh" 2>&1 >/dev/null || true)
case "$got" in
  *"plan: OWN_RUNNER_AUTHORS does not name both the pull request's author (mallory) and who started this run (ann); hosted runners only"*) echo "ok: a refused person is named with the variable" ;;
  *) echo "FAIL: a refused person is not named: $got" >&2; exit 1 ;;
esac
for name in PR_AUTHOR RUN_ACTOR; do
  yq -e ".runs.steps[] | select(.id == \"runners\") | .env | has(\"$name\")" "$here/action.yml" > /dev/null || { echo "FAIL: action.yml does not pass $name" >&2; exit 1; }
done
echo "ok: the action passes the author and the actor"
decide "a push stays hosted" '{"macos-15":"macos-15"}' push null
decide "a schedule stays hosted" '{"macos-15":"macos-15"}' schedule null
decide "a manual run stays hosted" '{"macos-15":"macos-15"}' workflow_dispatch null
decide "a pull request from a fork stays hosted" "$hostedjson" pull_request '[]' o/r someone/r
decide "a pull request with no head repository (a deleted fork) stays hosted" "$hostedjson" pull_request '[]' o/r ""
decide "a pull request with no repository of the workflow stays hosted" "$hostedjson" pull_request '[]' "" ""
decide "a pull request with an empty repository and a head repository stays hosted" "$hostedjson" pull_request '[]' "" o/r
decide "a fork with own true may still use the own machine" "$ownjson" pull_request '[]' o/r someone/r true
decide "a fork that carries the hosted label stays hosted" "$hostedjson" pull_request '["hosted-runners"]' o/r someone/r
decide "a push with a head repository set is unchanged" "$hostedjson" push null o/r o/r
decide "a repository name that only starts the same is another repository" "$hostedjson" pull_request '[]' o/r o/r2
msg=$(INPUTS_OWN="" EVENT=pull_request PR_LABELS='[]' REPO=o/r HEAD_REPO=someone/r INPUTS_HOSTED_LABEL=hosted-runners NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$fresh" \
      RESULT_FILE=/dev/null bash "$here/resolve_runners.sh" 2>&1 >/dev/null || true)
case "$msg" in
  *"plan: the pull request comes from another repository (someone/r); hosted runners only"*) echo "ok: a fork is refused with its message" ;;
  *) echo "FAIL: a fork is refused with its message: got $msg" >&2; exit 1 ;;
esac
msg=$(INPUTS_OWN="" EVENT=pull_request PR_LABELS='[]' REPO=o/r HEAD_REPO="" INPUTS_HOSTED_LABEL=hosted-runners NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$fresh" \
      RESULT_FILE=/dev/null bash "$here/resolve_runners.sh" 2>&1 >/dev/null || true)
case "$msg" in
  *"another repository (unknown); hosted runners only"*) echo "ok: an empty head repository is named unknown" ;;
  *) echo "FAIL: an empty head repository is named unknown: got $msg" >&2; exit 1 ;;
esac
msg=$(INPUTS_OWN="" EVENT=push PR_LABELS=null REPO=o/r HEAD_REPO="" INPUTS_HOSTED_LABEL=hosted-runners NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$fresh" \
      RESULT_FILE=/dev/null bash "$here/resolve_runners.sh" 2>&1 >/dev/null || true)
case "$msg" in
  *"another repository"*) echo "FAIL: a push does not print the fork message: got $msg" >&2; exit 1 ;;
  *) echo "ok: a push does not print the fork message" ;;
esac
if INPUTS_VARIABLES='[1]' INPUTS_LABELS=x INPUTS_MAX_AGE=1 RESULT_FILE=/dev/null bash "$here/resolve_runners.sh" 2>/dev/null; then echo "FAIL: variables that are no object are refused" >&2; exit 1; else echo "ok: variables that are no object are refused"; fi
default_labels=$(sed -n "/^  runner-labels:/,/^  own:/p" "$here/action.yml" | sed -n "s/^    default: '\(.*\)'$/\1/p")
case " $default_labels " in
  *" ubuntu-24.04-arm "*) echo "ok: the default labels hold the hosted Linux arm64 runner" ;;
  *) echo "FAIL: the default labels lack ubuntu-24.04-arm: $default_labels" >&2; exit 1 ;;
esac
got=$(INPUTS_OWN=true NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="$default_labels" INPUTS_VARIABLES='{}' \
      RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>/dev/null | sed -n 's/^runners=//p')
want='{"ubuntu-24.04":"ubuntu-24.04","ubuntu-24.04-arm":"ubuntu-24.04-arm","macos-15":"macos-15","macos-15-intel":"macos-15-intel","macos-26":"macos-26","xcode-27":"xcode-27","windows-2025-vs2026":"windows-2025-vs2026"}'
if [ "$got" = "$want" ]; then echo "ok: the default labels each resolve to themselves"; else echo "FAIL: default labels: got $got" >&2; exit 1; fi
unread_labels="$(EVENT=pull_request PR_LABELS='[]' LABELS_READ=false REPO=o/r HEAD_REPO=o/r NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS=macos-15 \
  INPUTS_VARIABLES="$(beat '{"seen":900,"labels":["self-hosted"],"for":["macos-15"]}')" RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>/dev/null | sed -n 's/^runners=//p')"
[ "$unread_labels" = '{"macos-15":"macos-15"}' ] || { echo "FAIL: labels that could not be read reached an own machine: $unread_labels" >&2; exit 1; }
echo "ok: labels that could not be read: hosted runners, since the hosted label may be among them"

echo "resolve_runners_test: all cases pass"