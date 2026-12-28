#!/usr/bin/env bash
# Proves check_android_emulator.sh offline, with an adb stub in a fake SDK.
#
# The check decides one thing: the device is on the level asked for. Covers: a
# device on the asked level passes and prints it; another level fails and names
# both; 37.0 means 37; no level asked means the default of the action file, and
# the real action.yml has a default the check can read; a device that does not
# answer fails, and one that keeps the call fails at its limit; a missing SDK or adb fails with what to do; a level that is not
# a number fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/sdk/platform-tools"
# adb: the level the device reports is DEVICE_SDK, with the carriage return a device adds.
cat > "$dir/sdk/platform-tools/adb" <<'STUB'
#!/usr/bin/env bash
[ -z "${HANG:-}" ] || sleep 30
case "$*" in
  "shell getprop ro.build.version.sdk") printf '%s\r\n' "${DEVICE_SDK:-}" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$dir/sdk/platform-tools/adb"
printf 'inputs:\n  api-level:\n    description: "level"\n    required: false\n    default: '"'33'"'\n  avd-cache:\n    default: '"'true'"'\n' > "$dir/action.yml"

# run <device level> [VAR=value]...: sets $status; output in $dir/out, $dir/err.
run() {
  local device="$1"
  shift
  status=0
  env DEVICE_SDK="$device" ANDROID_HOME="$dir/sdk" ANDROID_EMULATOR_ACTION="$dir/action.yml" "$@" \
    bash "$here/check_android_emulator.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

run 30 ANDROID_EMULATOR_LEVEL=30
[ "$status" = 0 ] || fail "a device on the asked level exited $status: $(cat "$dir/err")"
grep -F "sdk level 30" "$dir/out" > /dev/null || fail "the level is not printed: $(cat "$dir/out")"
ok "a device on the asked level passes, and the level is printed"

run 29 ANDROID_EMULATOR_LEVEL=30
[ "$status" = 1 ] || fail "another level exited $status, expected 1"
grep -F "::error::android-emulator: wanted API level 30 (asked for 30), found 29" "$dir/err" > /dev/null || fail "the error does not name both levels: $(cat "$dir/err")"
ok "another level fails, naming the level wanted and the one found"

run 37 ANDROID_EMULATOR_LEVEL=37.0
[ "$status" = 0 ] || fail "37.0 on a device of 37 exited $status: $(cat "$dir/err")"
ok "the level 37.0 means API 37"

run 33
[ "$status" = 0 ] || fail "the default level exited $status: $(cat "$dir/err")"
run 30
[ "$status" = 1 ] || fail "a device off the default level exited $status, expected 1"
grep -F "wanted API level 33" "$dir/err" > /dev/null || fail "the default level is not 33: $(cat "$dir/err")"
ok "no level asked means the default of the action file"

real="$(awk '/^  api-level:/ { f = 1 } f && /default:/ { gsub(/[^0-9.]/, ""); print; exit }' "$here/action.yml")"
[ -n "$real" ] || fail "the real action.yml has no default level the check can read"
run "${real%%.*}" ANDROID_EMULATOR_ACTION="$here/action.yml"
[ "$status" = 0 ] || fail "the real action's default level $real exited $status: $(cat "$dir/err")"
ok "the real action.yml's default level ($real) is read"

run "" ANDROID_EMULATOR_LEVEL=30
[ "$status" = 1 ] || fail "a silent device exited $status, expected 1"
grep -F "found no answer from the device" "$dir/err" > /dev/null || fail "the error does not say the device is silent: $(cat "$dir/err")"
ok "a device that does not answer fails"

SECONDS=0
run 30 ANDROID_EMULATOR_LEVEL=30 HANG=1 ANDROID_EMULATOR_ADB_LIMIT=0.5
[ "$status" = 1 ] || fail "a call that never ends exited $status, expected 1"
[ "$SECONDS" -lt 15 ] || fail "a call that never ends was not ended at its limit ($SECONDS s)"
grep -F "did not end in 0.5 seconds" "$dir/err" > /dev/null || fail "the error does not name the limit: $(cat "$dir/err")"
ok "a device that keeps the call for ever fails at ANDROID_EMULATOR_ADB_LIMIT"

status=0
env -u ANDROID_HOME bash "$here/check_android_emulator.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "no ANDROID_HOME exited $status, expected 1"
grep -F "ANDROID_HOME is not set" "$dir/err" > /dev/null || fail "no word of the missing variable: $(cat "$dir/err")"
status=0
ANDROID_HOME="$dir/none" bash "$here/check_android_emulator.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "no adb exited $status, expected 1"
grep -F "wanted adb at $dir/none/platform-tools/adb, found none" "$dir/err" > /dev/null || fail "no word of the missing adb: $(cat "$dir/err")"
ok "a missing SDK or adb fails with what is missing"

run 30 ANDROID_EMULATOR_LEVEL=latest
[ "$status" = 1 ] || fail "a level that is not a number exited $status, expected 1"
grep -F "the level latest is not an API level" "$dir/err" > /dev/null || fail "the error does not name the level: $(cat "$dir/err")"
ok "a level that is not a number fails"

echo "check_android_emulator_test: all cases pass"
