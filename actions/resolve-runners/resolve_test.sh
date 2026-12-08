#!/usr/bin/env bash
# Tests of resolve.sh: run it with fixed inputs and compare the `runners` line.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fail=0
check() { # name, expected runners JSON, variables JSON
  local got
  got=$(OWN=true NOW=1000 MAX_AGE=180 LABELS="ubuntu-24.04 macos-15 macos-15-intel windows-2025-vs2026" VARIABLES="$3" \
        GITHUB_OUTPUT=/dev/stdout bash "$here/resolve.sh" 2>/dev/null | sed -n 's/^runners=//p')
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "  expected $2"; echo "  got      $got"; fail=1; fi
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
got=$(OWN=false NOW=1000 MAX_AGE=180 LABELS="macos-15" VARIABLES="$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')" \
      GITHUB_OUTPUT=/dev/stdout bash "$here/resolve.sh" 2>/dev/null | sed -n 's/^runners=//p')
if [ "$got" = '{"macos-15":"macos-15"}' ]; then echo "ok   own false: a fresh heartbeat is not used"; else echo "FAIL own false: got $got"; fail=1; fi
fresh=$(beat '{"seen":900,"labels":["self-hosted","macOS","vm"],"for":["macos-15"]}')
decide() { # name, expected, EVENT, PR_LABELS
  local got
  got=$(OWN="" EVENT="$3" PR_LABELS="$4" HOSTED_LABEL=hosted-runners NOW=1000 MAX_AGE=180 LABELS="macos-15" VARIABLES="$fresh" \
        GITHUB_OUTPUT=/dev/stdout bash "$here/resolve.sh" 2>/dev/null | sed -n 's/^runners=//p')
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: got $got"; fail=1; fi
}
decide "a pull request may use the own machine" '{"macos-15":["self-hosted","macOS","vm"]}' pull_request '["ready-to-test"]'
decide "a pull request with no labels may too" '{"macos-15":["self-hosted","macOS","vm"]}' pull_request '[]'
decide "a pull request with the hosted label stays hosted" '{"macos-15":"macos-15"}' pull_request '["ready-to-test","hosted-runners"]'
decide "a push stays hosted" '{"macos-15":"macos-15"}' push null
decide "a schedule stays hosted" '{"macos-15":"macos-15"}' schedule null
decide "a manual run stays hosted" '{"macos-15":"macos-15"}' workflow_dispatch null
if VARIABLES='[1]' LABELS=x MAX_AGE=1 GITHUB_OUTPUT=/dev/null bash "$here/resolve.sh" 2>/dev/null; then echo "FAIL variables that are no object are refused"; fail=1; else echo "ok   variables that are no object are refused"; fi
exit "$fail"
