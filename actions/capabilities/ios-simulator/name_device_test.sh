#!/usr/bin/env bash
# Tests: name_device.sh mac_load.sh
# Proves name_device.sh offline. Nothing is booted: a stub stands in for xcrun
# and logs every call. Covers:
#   name     the id futureware's step gave is waited for with simctl bootstatus
#            -b, written as udid to RESULT_FILE, and as IOS_SIMULATOR_UDID to
#            the row's env file
#   again    after a boot that failed by itself, the new device is the one that is
#            written, so that the row runs on it (boot_runtimes_test.sh has the rest)
#   hang     a device that never boots fails at IOS_SIMULATOR_BOOT_LIMIT, with the booted
#            devices and the load of the Mac, and nothing is written
#   refusal  an empty id fails naming the cause, before any xcrun call
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/name_device.sh"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "xcrun $*" >> "$STATE/calls"
case "$2" in "${HANG:-no call}") echo "Waiting on BackBoard"; sleep 30 ;; esac
case "$*" in
  "simctl list devices -j") echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-2":[{"udid":"FIRST","name":"iPhone 17","deviceTypeIdentifier":"type-17"}]}}' ;;
  "simctl list devices booted") echo "the booted devices of the stub" ;;
  "simctl spawn "*" log show "*) [ -z "${HANG_LOG:-}" ] || exec sleep 30; echo "datamigrator: plugin x exceeded its watchdog" ;;
  "simctl spawn "*) echo "com.apple.springboard.lockstate 0" ;;
  "simctl create "*) echo SECOND ;;
  "simctl bootstatus FIRST -b") printf '[t] Status=3, isTerminal=YES, Elapsed=01:05.\n\tData Migration Failed\n'; exit 1 ;;
esac
STUB
chmod +x "$dir/bin/xcrun"

# run <case> <udid>: runs the script for one case, with its own state folder.
# Sets $status, $STATE and $udid_in.
run() {
  STATE="$dir/$1"
  udid_in="$2"
  mkdir -p "$STATE/runner"
  : > "$STATE/calls"
  : > "$STATE/result"
  status=0
  env STATE="$STATE" PATH="$dir/bin:$PATH" RESULT_FILE="$STATE/result" RUNNER_TEMP="$STATE/runner" \
    IOS_SIMULATOR_HOME="$STATE/home" IOS_SIMULATOR_EVIDENCE="$STATE/results" \
    SIMULATOR_UDID="$udid_in" bash "$script" > "$STATE/out" 2> "$STATE/err" || status=$?
}

udid="AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"

run named "$udid"
[ "$status" = 0 ] || { cat "$STATE/err" >&2; fail "a named device exited $status"; }
grep -F -x "xcrun simctl bootstatus $udid -b" "$STATE/calls" > /dev/null \
  || fail "bootstatus was not called with the id: $(cat "$STATE/calls")"
grep -F -x "udid=$udid" "$STATE/result" > /dev/null \
  || fail "no udid line in the result file: $(cat "$STATE/result")"
grep -F -x "export IOS_SIMULATOR_UDID=$udid" "$STATE/runner/run-env.sh" > /dev/null \
  || fail "no IOS_SIMULATOR_UDID line in the env file: $(cat "$STATE/runner/run-env.sh" 2>/dev/null || true)"
ok "the id is waited for, written as udid, and written as IOS_SIMULATOR_UDID to the env file"

run again FIRST
[ "$status" = 0 ] || { cat "$STATE/err" >&2; fail "a second device that boots exited $status"; }
grep -F "::warning::ios-simulator: the row's device: the device did not boot: [t] Status=3, isTerminal=YES, Elapsed=01:05. Data Migration Failed; booting once more, with a new device" "$STATE/out" > /dev/null || fail "the second device is not said: $(cat "$STATE/out")"
grep -Fx "xcrun simctl create iPhone 17 type-17 com.apple.CoreSimulator.SimRuntime.iOS-26-2" "$STATE/calls" > /dev/null || fail "the new device is of another kind: $(cat "$STATE/calls")"
[ "$(cat "$STATE/result")" = udid=SECOND ] || fail "the result names another device: $(cat "$STATE/result")"
grep -F -x "export IOS_SIMULATOR_UDID=SECOND" "$STATE/runner/run-env.sh" > /dev/null || fail "the row gets another device: $(cat "$STATE/runner/run-env.sh")"
ok "a row whose device failed to boot by itself runs on the new one"

kept="$STATE/results/ios-simulator-failed-boot-FIRST"
grep -F "datamigrator: plugin x exceeded its watchdog" "$kept-device.log" > /dev/null || fail "the phone's log is not kept: $(ls "$STATE/results")"
grep -F "Data Migration Failed" "$kept-bootstatus.log" > /dev/null || fail "what bootstatus said is not kept"
grep -F "datamigrator: plugin x exceeded its watchdog" "$STATE/out" > /dev/null || fail "the line is not in the job's log: $(cat "$STATE/out")"
[ "$(grep -n -F -x "xcrun simctl delete FIRST" "$STATE/calls" | cut -d: -f1)" -gt "$(grep -n -F "log show" "$STATE/calls" | cut -d: -f1 | tail -n 1)" ] ||
  fail "the device was deleted before its log was read: $(cat "$STATE/calls")"
ok "what the failed device says of itself is kept, and said in the log, before it is deleted"

SECONDS=0
export HANG_LOG=1 IOS_SIMULATOR_ACCOUNT_LIMIT=0.5
run mute FIRST
unset HANG_LOG IOS_SIMULATOR_ACCOUNT_LIMIT
[ "$status" = 0 ] || { cat "$STATE/err" >&2; fail "a device whose log never answers exited $status"; }
[ "$SECONDS" -lt 15 ] || fail "the log was not ended at its limit ($SECONDS s)"
[ "$(cat "$STATE/result")" = udid=SECOND ] || fail "no second device after a log that never answers: $(cat "$STATE/result")"
ok "a log that never answers is ended at IOS_SIMULATOR_ACCOUNT_LIMIT, and the second device still boots"

SECONDS=0
export HANG=bootstatus IOS_SIMULATOR_BOOT_LIMIT=0.5
run hang "$udid"
unset HANG IOS_SIMULATOR_BOOT_LIMIT
[ "$status" = 1 ] || fail "a device that never boots exited $status, expected 1"
[ "$SECONDS" -lt 15 ] || fail "a device that never boots was not ended at its limit ($SECONDS s)"
grep -F "did not end in 0.5 seconds" "$STATE/err" > /dev/null || fail "the limit is not named: $(cat "$STATE/err")"
grep -F "Waiting on BackBoard" "$STATE/out" > /dev/null || fail "what the device waited on is not in the log: $(cat "$STATE/out")"
grep -F "the booted devices of the stub" "$STATE/out" > /dev/null || fail "the booted devices are not printed: $(cat "$STATE/out")"
if grep "simctl create" "$STATE/calls" > /dev/null; then fail "a hang got a second device: $(cat "$STATE/calls")"; fi
[ ! -s "$STATE/result" ] || fail "a result was written for a device that never booted: $(cat "$STATE/result")"
ok "a device that never boots fails at IOS_SIMULATOR_BOOT_LIMIT, with no result"

run empty ""
[ "$status" = 1 ] || fail "an empty id exited $status, expected 1"
grep -F "gave no udid" "$STATE/err" > /dev/null || fail "the empty id is not named: $(cat "$STATE/err")"
[ ! -s "$STATE/calls" ] || fail "xcrun was called for an empty id: $(cat "$STATE/calls")"
[ ! -s "$STATE/result" ] || fail "a result was written for an empty id: $(cat "$STATE/result")"
ok "an empty id fails naming the cause, before any xcrun call, with no result"

echo "name_device_test: all cases pass"
