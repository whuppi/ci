#!/usr/bin/env bash
# Proves check_ios_simulator.sh offline, with stubs for simctl and PlistBuddy.
#
# The check decides one thing: the booted device is on the runtime asked for,
# with Safari of that version. Covers: the one booted device on the newest
# runtime with a matching Safari passes; a device on an older runtime fails when
# the newest is asked and passes when its own version is asked; a runtime the
# machine lists with a patch number matches the version without it; the
# capability's reported version, when given alone, must be the one booted; with
# its reported build the device itself is asked, the build must be that one and
# the list of runtimes is not asked for; a Safari of
# another version fails; no booted device and two booted devices fail; a device
# named by its id is read even when two are booted; a runtime that is not
# available is never the newest; a simctl call that never ends fails at its limit.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# Three runtimes: iOS 18.6, iOS 26.0.1 and iOS 27.0, which is not available.
cat > "$dir/runtimes.json" <<'JSON'
{"runtimes":[
 {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-18-6","platform":"iOS","version":"18.6","isAvailable":true},
 {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-0","platform":"iOS","version":"26.0.1","isAvailable":true},
 {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","platform":"iOS","version":"27.0","isAvailable":false},
 {"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-26-0","platform":"watchOS","version":"30.0","isAvailable":true}
]}
JSON
# Booted device sets: the runtime each device is on.
printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"udid":"AAAA","state":"Booted"}],"com.apple.CoreSimulator.SimRuntime.iOS-18-6":[]}}\n' > "$dir/booted-newest.json"
printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[],"com.apple.CoreSimulator.SimRuntime.iOS-18-6":[{"udid":"BBBB","state":"Booted"}]}}\n' > "$dir/booted-older.json"
printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[],"com.apple.CoreSimulator.SimRuntime.iOS-18-6":[]}}\n' > "$dir/booted-none.json"
printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"udid":"AAAA","state":"Booted"}],"com.apple.CoreSimulator.SimRuntime.iOS-18-6":[{"udid":"BBBB","state":"Booted"}]}}\n' > "$dir/booted-two.json"

cat > "$dir/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$FIXTURES/calls"
case "$*" in *"${HANG:-no call}"*) sleep 30 ;; esac
case "$*" in
  "simctl list runtimes -j") cat "$FIXTURES/runtimes.json" ;;
  "simctl list devices booted -j") cat "$FIXTURES/$BOOTED.json" ;;
  "simctl getenv "*" SIMULATOR_RUNTIME_BUILD_VERSION") echo "${DEVICE_BUILD:-23A8464}" ;;
  "simctl get_app_container "*" com.apple.mobilesafari") echo "$FIXTURES/safari" ;;
  *) echo "xcrun stub: unexpected: $*" >&2; exit 1 ;;
esac
STUB
cat > "$dir/plistbuddy" <<'STUB'
#!/usr/bin/env bash
[ "$*" = "-c Print :CFBundleShortVersionString $FIXTURES/safari/Info.plist" ] || { echo "plistbuddy stub: unexpected: $*" >&2; exit 1; }
echo "$SAFARI"
STUB
chmod +x "$dir/xcrun" "$dir/plistbuddy"

# run <booted fixture> <Safari version> [VAR=value]...: sets $status; output in $dir/out, $dir/err.
run() {
  local booted="$1" safari="$2"
  shift 2
  status=0
  env -u IOS_SIMULATOR_UDID -u IOS_SIMULATOR_RUNTIME -u IOS_SIMULATOR_VERSION -u IOS_SIMULATOR_BUILD \
    FIXTURES="$dir" BOOTED="$booted" SAFARI="$safari" IOS_SIMULATOR_XCRUN="$dir/xcrun" IOS_SIMULATOR_PLISTBUDDY="$dir/plistbuddy" "$@" \
    bash "$here/check_ios_simulator.sh" > "$dir/out" 2> "$dir/err" || status=$?
}
err_has() { grep -F "$1" "$dir/err" > /dev/null || fail "the error lacks '$1': $(cat "$dir/err")"; }

run booted-newest 26.0
[ "$status" = 0 ] || fail "the newest runtime exited $status: $(cat "$dir/err")"
grep -F "booted 26.0.1, newest listed 26.0.1" "$dir/out" > /dev/null || fail "the runtimes are not printed: $(cat "$dir/out")"
grep -F "Safari 26.0" "$dir/out" > /dev/null || fail "Safari is not printed: $(cat "$dir/out")"
ok "the one booted device on the newest runtime, with its Safari, passes"

run booted-older 18.6
[ "$status" = 1 ] || fail "an older runtime exited $status, expected 1"
err_has "wanted the newest runtime the machine lists, 26.0.1, found the device on 18.6"
ok "a device on an older runtime fails when the newest is asked, and a runtime that is not available is not the newest"

run booted-older 18.6 IOS_SIMULATOR_RUNTIME=18.6
[ "$status" = 0 ] || fail "the asked older runtime exited $status: $(cat "$dir/err")"
run booted-newest 26.0.1 IOS_SIMULATOR_RUNTIME=26.0
[ "$status" = 0 ] || fail "26.0 against a listed 26.0.1 exited $status: $(cat "$dir/err")"
run booted-newest 26.0 IOS_SIMULATOR_RUNTIME=18.6
[ "$status" = 1 ] || fail "another asked runtime exited $status, expected 1"
err_has "wanted the runtime 18.6, found the device on 26.0.1"
ok "a version is matched as it is or as a listed patch version, and another one fails"

run booted-newest 26.0 IOS_SIMULATOR_VERSION=26.0.1
[ "$status" = 0 ] || fail "the reported version exited $status: $(cat "$dir/err")"
run booted-newest 26.0 IOS_SIMULATOR_VERSION=26.0
[ "$status" = 1 ] || fail "another reported version exited $status, expected 1"
err_has "wanted the runtime the capability reported, 26.0, found the device on 26.0.1"
ok "the version the capability reported must be the one booted"

printf '26.0.1\tx\ty\tz\t26\t26.0\t\t\t25.9\n' > "$dir/safari.txt"
run booted-newest 25.9 IOS_SIMULATOR_TABLE="$dir/safari.txt"
[ "$status" = 0 ] || fail "the table's Safari exited $status: $(cat "$dir/err")"
run booted-newest 26.0 IOS_SIMULATOR_TABLE="$dir/safari.txt"
[ "$status" = 1 ] || fail "a Safari other than the table's exited $status, expected 1"
err_has "wanted Safari 25.9 for the runtime 26.0.1, found Safari 26.0"
ok "a runtime whose line has a safari column wants that Safari"

# 26.0 and 26.0.1 share a runtime identifier; their builds do not.
: > "$dir/calls"
run booted-newest 26.0 IOS_SIMULATOR_VERSION=26.0.1 IOS_SIMULATOR_BUILD=23A8464
[ "$status" = 0 ] || fail "the reported build exited $status: $(cat "$dir/err")"
grep -F 'list runtimes' "$dir/calls" > /dev/null && fail "the list of runtimes was asked for: $(cat "$dir/calls")"
run booted-newest 26.0 IOS_SIMULATOR_VERSION=26.0.1 IOS_SIMULATOR_BUILD=23A8464 DEVICE_BUILD=23A343
[ "$status" = 1 ] || fail "another build exited $status, expected 1"
err_has "wanted the runtime the capability reported, build 23A8464, found the device on build 23A343"
ok "with the reported build the device itself is asked, 26.0 and 26.0.1 are told apart, and the list of runtimes is not asked for"

run booted-newest 18.6
[ "$status" = 1 ] || fail "another Safari exited $status, expected 1"
err_has "wanted Safari 26.0 for the runtime 26.0.1, found Safari 18.6"
ok "a Safari of another version fails"

run booted-none 26.0
[ "$status" = 1 ] || fail "no device exited $status, expected 1"
err_has "wanted one booted simulator, found none"
run booted-two 26.0
[ "$status" = 1 ] || fail "two devices exited $status, expected 1"
err_has "wanted one booted simulator, found several: AAAA BBBB"
ok "no booted device and two booted devices fail"

run booted-two 26.0 IOS_SIMULATOR_UDID=AAAA
[ "$status" = 0 ] || fail "a named device exited $status: $(cat "$dir/err")"
run booted-two 26.0 IOS_SIMULATOR_UDID=CCCC
[ "$status" = 1 ] || fail "a device that is not booted exited $status, expected 1"
err_has "wanted the device CCCC booted, found it is not among the booted ones"
ok "a named device is the one read, and a device that is not booted fails"

for call in "list runtimes" "list devices" getenv get_app_container; do
  SECONDS=0
  build=""
  [ "$call" != getenv ] || build=23A8464
  run booted-newest 26.0 HANG="$call" IOS_SIMULATOR_VERSION=26.0.1 IOS_SIMULATOR_BUILD="$build" IOS_SIMULATOR_COMMAND_LIMIT=0.5
  [ "$status" != 0 ] || fail "$call never answered and the check passed"
  [ "$SECONDS" -lt 15 ] || fail "$call was not ended at its limit ($SECONDS s)"
  err_has "did not end in 0.5 seconds"
done
ok "a simctl call that never ends fails at IOS_SIMULATOR_COMMAND_LIMIT"

# A newer runtime made for one phone alone is not the newest of another phone.
cat > "$dir/runtimes.json" <<'JSON'
{"runtimes":[
 {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-0","platform":"iOS","version":"26.0.1","isAvailable":true,
  "supportedDeviceTypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16"}]},
 {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-1","platform":"iOS","version":"27.1","isAvailable":true,
  "supportedDeviceTypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"}]}
]}
JSON
printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"udid":"AAAA","state":"Booted","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16"}]}}\n' > "$dir/booted-phone.json"
run booted-phone 26.0
[ "$status" = 0 ] || fail "the newest runtime with the phone exited $status: $(cat "$dir/err")"
grep -F "newest listed 26.0.1" "$dir/out" > /dev/null || fail "a runtime without the phone counts as the newest: $(cat "$dir/out")"
ok "a newer runtime that lacks the booted phone is not the newest"

echo "check_ios_simulator_test: all cases pass"
