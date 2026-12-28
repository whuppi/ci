#!/usr/bin/env bash
# Tests: name_device.sh
# Proves name_device.sh offline. Nothing is booted: a stub stands in for xcrun
# and logs every call. Covers:
#   name     the id futureware's step gave is waited for with simctl bootstatus
#            -b, written as udid to RESULT_FILE, and as IOS_SIMULATOR_UDID to
#            the row's env file
#   hang     a device that never boots fails at IOS_SIMULATOR_BOOT_LIMIT, and
#            nothing is written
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
case "$2" in "${HANG:-no call}") sleep 30 ;; esac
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

SECONDS=0
export HANG=bootstatus IOS_SIMULATOR_BOOT_LIMIT=0.5
run hang "$udid"
unset HANG IOS_SIMULATOR_BOOT_LIMIT
[ "$status" = 124 ] || fail "a device that never boots exited $status, expected 124"
[ "$SECONDS" -lt 15 ] || fail "a device that never boots was not ended at its limit ($SECONDS s)"
grep -F "did not end in 0.5 seconds" "$STATE/err" > /dev/null || fail "the limit is not named: $(cat "$STATE/err")"
[ ! -s "$STATE/result" ] || fail "a result was written for a device that never booted: $(cat "$STATE/result")"
ok "a device that never boots fails at IOS_SIMULATOR_BOOT_LIMIT, with no result"

run empty ""
[ "$status" = 1 ] || fail "an empty id exited $status, expected 1"
grep -F "gave no udid" "$STATE/err" > /dev/null || fail "the empty id is not named: $(cat "$STATE/err")"
[ ! -s "$STATE/calls" ] || fail "xcrun was called for an empty id: $(cat "$STATE/calls")"
[ ! -s "$STATE/result" ] || fail "a result was written for an empty id: $(cat "$STATE/result")"
ok "an empty id fails naming the cause, before any xcrun call, with no result"

echo "name_device_test: all cases pass"
