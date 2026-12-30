#!/usr/bin/env bash
# Waits, after the boot of a simulator, until the Mac answers simctl quickly again, and
# checks on iOS 27 that the daemons of quiet_services.txt were kept off.
#
# The check, on iOS 27 alone: the device's store still holds every label as off, and,
# once the Mac answers, none of them runs. One that does not hold (another store,
# another format, a daemon that started all the same) is an error that names it, and
# the script goes on: a row is judged by whether the Mac gets quick, not by the list
# alone. The device is asked last, since on a busy Mac that call took eleven minutes.
#
# The wait: a booted device can leave a small Mac so busy for minutes that
# `simctl` takes two minutes to answer, and a test run started then fails. The
# signal is the call that was measured slow, `simctl list runtimes -j`: two
# answers in a row within IOS_SIMULATOR_ANSWER_LIMIT seconds, with a pause
# between them. Nothing is waited for by a fixed time. It does not wait for a quiet
# Mac: the one-minute load was still 205 and 240 when it ended before two runs of
# the Safari suite, which passed.
#
# Env:
#   IOS_SIMULATOR_SERVICES    the list of labels (default quiet_services.txt beside this script)
#   IOS_SIMULATOR_STORE_ROOT  folder of the devices' stores (default /private/var/tmp)
#   IOS_SIMULATOR_PLUTIL      the property list tool (default plutil)
# Usage: wait_simulator.sh <udid> [<version of its iOS>]
: "${IOS_SIMULATOR_ANSWER_LIMIT:=10}"    # seconds within which an answer counts as quick
: "${IOS_SIMULATOR_READY_LIMIT:=900}"    # seconds the Mac may take to answer quickly twice in a row
: "${IOS_SIMULATOR_READY_PAUSE:=20}"     # seconds between two calls
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
export BOUNDED_SUBJECT=ios-simulator

udid="${1:-}"
[ -n "$udid" ] || { echo "::error::ios-simulator: wait_simulator.sh needs the device's udid" >&2; exit 1; }
list="${IOS_SIMULATOR_SERVICES:-$here/quiet_services.txt}"
store="${IOS_SIMULATOR_STORE_ROOT:-/private/var/tmp}/com.apple.CoreSimulator.SimDevice.$udid/disabled.plist"
quieted=0
case "${2:-}" in 27 | 27.*) quieted=1 ;; esac
labels="$(awk '!/^#/ && NF { print $1 }' "$list")"
[ -n "$labels" ] || { echo "::error::ios-simulator: $list names no daemon" >&2; exit 1; }

# wrong <text>: an error of the check, which does not end the script.
wrong() { echo "::error::ios-simulator: $*" >&2; }

check_store() {
  local xml missing
  [ -f "$store" ] || { wrong "no $store: the device keeps its overrides elsewhere, so the daemons may be on"; return 0; }  # passes: the wait decides
  xml="$("${IOS_SIMULATOR_PLUTIL:-plutil}" -convert xml1 -o - "$store" 2>/dev/null)" ||
    { wrong "$store is not a property list, so the daemons may be on"; return 0; }  # passes: the wait decides
  missing="$(awk 'NR == FNR { if ($0 ~ /<key>/) { k = $0; sub(/^.*<key>/, "", k); sub(/<\/key>.*$/, "", k); next_key = k }
      if ($0 ~ /<true\/>/ && next_key != "") { off[next_key] = 1; next_key = "" } next }
    !($0 in off) { print }' <(printf '%s\n' "$xml") <(printf '%s\n' "$labels") | tr '\n' ' ')"
  [ -z "$missing" ] || wrong "$store no longer holds these as off: $missing"
}

check_running() {
  local jobs running
  jobs="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl spawn "$udid" launchctl list)" ||
    { wrong "the device's jobs could not be listed, so whether the daemons run is unknown"; return 0; }  # passes: the Mac answers, which decides
  running="$(awk 'NR == FNR { off[$0] = 1; next } $1 ~ /^[0-9]+$/ && ($3 in off) { print $3 }' <(printf '%s\n' "$labels") <(printf '%s\n' "$jobs") | tr '\n' ' ')"
  [ -z "$running" ] || wrong "these run although written off: $running"
}

[ "$quieted" = 0 ] || check_store

quick=0
calls=0
last=none
answers_quickly() {
  local began status=0
  began="$(clock_at)"
  calls=$((calls + 1))
  bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list runtimes -j > /dev/null || status=$?
  last="$(awk -v a="$began" -v b="$(clock_at)" 'BEGIN { printf "%.1f", b - a }') seconds, exit $status"
  if [ "$status" = 0 ] && awk -v a="$began" -v b="$(clock_at)" -v l="$IOS_SIMULATOR_ANSWER_LIMIT" 'BEGIN { exit !(b - a <= l) }'; then
    quick=$((quick + 1))
  else
    quick=0
  fi
  [ "$quick" -ge 2 ]
}

start="$(clock_at)"
if ! WAIT_SUBJECT=ios-simulator wait_until "$IOS_SIMULATOR_READY_LIMIT" "$IOS_SIMULATOR_READY_PAUSE" answers_quickly; then
  echo "::error::ios-simulator: the Mac did not answer 'simctl list runtimes' within $IOS_SIMULATOR_ANSWER_LIMIT seconds twice in a row, in $calls calls over $IOS_SIMULATOR_READY_LIMIT seconds; the last took $last" >&2
  uptime >&2 || true
  exit 1
fi
echo "ios-simulator: the Mac answers again after $(awk -v a="$start" -v b="$(clock_at)" 'BEGIN { printf "%.0f", b - a }') seconds and $calls calls; the last took $last"
uptime || true
[ "$quieted" = 0 ] || check_running
