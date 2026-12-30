#!/usr/bin/env bash
# Tests of resolve_runners.sh: run it with fixed inputs and compare the `runners` line.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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
got=$(INPUTS_OWN=false NOW=1000 INPUTS_MAX_AGE=180 INPUTS_LABELS="macos-15" INPUTS_VARIABLES="$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')" \
      RESULT_FILE=/dev/stdout bash "$here/resolve_runners.sh" 2>/dev/null | sed -n 's/^runners=//p')
if [ "$got" = '{"macos-15":"macos-15"}' ]; then echo "ok: own false: a fresh heartbeat is not used"; else echo "FAIL: own false: got $got" >&2; exit 1; fi
fresh=$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')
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