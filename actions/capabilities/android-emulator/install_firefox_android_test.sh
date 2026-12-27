#!/usr/bin/env bash
# Tests: actions/capabilities/android-emulator/install_firefox_android.sh
# Offline: a stub adb and a stub download program stand in for the emulator and
# the network. Covers: the APK of the emulator's ABI is fetched from the
# address of the pin, with the pinned sha256 of that ABI, and installed on the
# emulator's serial; the GeckoView config, with the two persist() prefs and no
# limit on a script's time, is pushed, the package is made the debug app and the app force-stopped, and both
# the config and the debug app setting are read back; an ABI with no pin, a
# failed download, a failed install, an install that leaves no package and each
# failed Gecko prefs step are errors that say which.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

prefs='prefs:
  dom.storageManager.prompt.testing: true
  dom.storageManager.prompt.testing.allow: true
  dom.max_script_run_time: 0'
printf '%s\n' "$prefs" > "$dir/want-config"
config=/data/local/tmp/org.mozilla.firefox-geckoview-config.yaml

# shellcheck source=/dev/null
source "$root/tool/versions.env"

# adb answers the ABI of STUB_ABI, records every call, fails an install when
# STUB_INSTALL_EXIT is set, and lists the package unless STUB_NO_PACKAGE is set.
# A push keeps the local file beside the calls; set-debug-app, force-stop and
# chmod fail on their STUB_*_EXIT; settings answers STUB_DEBUG_APP (the package
# when unset); cat answers STUB_CONFIG_OUT when set, else the pushed file.
cat > "$dir/adb" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  *"getprop ro.product.cpu.abi"*) printf '%s\r\n' "$STUB_ABI" ;;
  *" install "*) [ -z "${STUB_INSTALL_HANG:-}" ] || sleep 30; exit "${STUB_INSTALL_EXIT:-0}" ;;
  *"pm list packages"*) [ -n "${STUB_NO_PACKAGE:-}" ] || printf 'package:org.mozilla.firefox\r\n' ;;
  *" push "*)
    [ -z "${STUB_PUSH_EXIT:-}" ] || exit "$STUB_PUSH_EXIT"
    cp "$4" "${CALLS%/*}/pushed" ;;
  *"shell chmod 644 "*) exit "${STUB_CHMOD_EXIT:-0}" ;;
  *"shell am set-debug-app"*) exit "${STUB_SET_DEBUG_EXIT:-0}" ;;
  *"shell am force-stop"*) exit "${STUB_FORCE_STOP_EXIT:-0}" ;;
  *"shell settings get global debug_app"*) printf '%s\r\n' "${STUB_DEBUG_APP-org.mozilla.firefox}" ;;
  *"shell cat /data/local/tmp/org.mozilla.firefox-geckoview-config.yaml"*)
    if [ -n "${STUB_CONFIG_OUT:-}" ]; then printf '%s\r\n' "$STUB_CONFIG_OUT"; else cat "${CALLS%/*}/pushed"; fi ;;
esac
STUB
# The download program records its arguments, writes a file, and fails when STUB_FETCH_EXIT is set.
cat > "$dir/fetch" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$CALLS"
[ -z "${STUB_FETCH_EXIT:-}" ] || exit "$STUB_FETCH_EXIT"
echo apk > "$3"
STUB
chmod +x "$dir/adb" "$dir/fetch"

# run <expected exit> [VAR=value...]: output in $dir/out and $dir/err.
run() {
  local want="$1"; shift
  : > "$dir/calls"
  local status=0
  env CALLS="$dir/calls" ANDROID_EMULATOR_ADB="$dir/adb" ANDROID_EMULATOR_FETCH_VERIFIED="$dir/fetch" ANDROID_EMULATOR_SERIAL=emulator-5554 "$@" \
    bash "$here/install_firefox_android.sh" > "$dir/out" 2> "$dir/err" || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" "$dir/err" >&2; fail "exit $status, expected $want, for: $*"; }
}

base="https://archive.mozilla.org/pub/fenix/releases/$FIREFOX_ANDROID_VERSION/android"

run 0 STUB_ABI=x86_64
grep -Fx "fetch $base/fenix-$FIREFOX_ANDROID_VERSION-android-x86_64/fenix-$FIREFOX_ANDROID_VERSION.multi.android-x86_64.apk $FIREFOX_ANDROID_SHA256_X86_64" "$dir/calls" > /dev/null \
  || { cat "$dir/calls" >&2; fail "x86_64: the download was not the pinned APK with the pinned hash"; }
grep -E '^-s emulator-5554 install /' "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "x86_64: the APK was not installed on the serial"; }
cmp -s "$dir/want-config" "$dir/pushed" || { cat "$dir/pushed" >&2; fail "x86_64: the pushed GeckoView config is not the two persist() prefs and no script limit"; }
grep -E "^-s emulator-5554 push /.*/geckoview-config.yaml $config$" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "x86_64: the GeckoView config was not pushed to $config"; }
grep -Fx -- "-s emulator-5554 shell chmod 644 $config" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "x86_64: the GeckoView config was not made readable"; }
grep -Fx -- "-s emulator-5554 shell am set-debug-app --persistent org.mozilla.firefox" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "x86_64: org.mozilla.firefox was not made the debug app"; }
grep -Fx -- "-s emulator-5554 shell am force-stop org.mozilla.firefox" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "x86_64: Firefox was not force-stopped after the setup"; }
grep -Fx -- "-s emulator-5554 shell settings get global debug_app" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "x86_64: the debug app setting was not read back"; }
grep -Fx -- "-s emulator-5554 shell cat $config" "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "x86_64: the GeckoView config was not read back"; }
ok "an x86_64 emulator gets the x86_64 APK, verified by its pinned hash, installed on its serial, and its prefs (persist() answered, no script limit) are set and read back"

run 0 STUB_ABI=arm64-v8a
grep -Fx "fetch $base/fenix-$FIREFOX_ANDROID_VERSION-android-arm64-v8a/fenix-$FIREFOX_ANDROID_VERSION.multi.android-arm64-v8a.apk $FIREFOX_ANDROID_SHA256_ARM64_V8A" "$dir/calls" > /dev/null \
  || { cat "$dir/calls" >&2; fail "arm64-v8a: the download was not the pinned APK with the pinned hash"; }
ok "an arm64-v8a emulator gets the arm64-v8a APK and its hash"

run 0 STUB_ABI=x86_64 ANDROID_EMULATOR_SERIAL=emulator-5556
grep -E '^-s emulator-5556 install /' "$dir/calls" > /dev/null || { cat "$dir/calls" >&2; fail "ANDROID_EMULATOR_SERIAL did not name the device"; }
ok "ANDROID_EMULATOR_SERIAL names the emulator"

run 1 STUB_ABI=armeabi-v7a
grep -F "no Firefox for Android is pinned for the emulator's ABI 'armeabi-v7a'" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "an ABI with no pin: no error naming it"; }
! grep -F "fetch " "$dir/calls" > /dev/null || fail "an ABI with no pin still downloaded"
ok "an ABI with no pin is an error, and nothing is downloaded"

run 1 STUB_ABI=x86_64 STUB_FETCH_EXIT=1
grep -F "could not be fetched and verified" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a failed download: no error"; }
! grep -F " install " "$dir/calls" > /dev/null || fail "a failed download still installed"
ok "a download that fails verification installs nothing and is an error"

run 1 STUB_ABI=x86_64 STUB_INSTALL_EXIT=3
grep -F "adb install of Firefox failed (exit 3)" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a failed install: no error with its code"; }
ok "a failed install is an error with its code"

SECONDS=0
run 1 STUB_ABI=x86_64 STUB_INSTALL_HANG=1 ANDROID_EMULATOR_FIREFOX_LIMIT=0.3
[ "$SECONDS" -lt 20 ] || fail "a hung install was not ended at its limit ($SECONDS s)"
grep -F "did not end in 0.3 seconds" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a hung install: the limit is not named"; }
grep -F "adb install of Firefox failed (exit 124)" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a hung install: no error with exit 124"; }
ok "an install that never ends is ended at ANDROID_EMULATOR_FIREFOX_LIMIT and is an error"

run 1 STUB_ABI=x86_64 STUB_NO_PACKAGE=1
grep -F "without the package org.mozilla.firefox" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "no package after the install: no error"; }
ok "an install that leaves no package is an error"

run 1 STUB_ABI=x86_64 STUB_PUSH_EXIT=1
grep -F "the GeckoView config could not be pushed to $config (exit 1)" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a failed push: no error naming the config and the code"; }
! grep -F "am set-debug-app" "$dir/calls" > /dev/null || fail "a failed push still set the debug app"
ok "a GeckoView config that cannot be pushed is an error naming the file and its code"

run 1 STUB_ABI=x86_64 STUB_SET_DEBUG_EXIT=2
grep -F "am set-debug-app could not make org.mozilla.firefox the debug app (exit 2)" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a failed set-debug-app: no error naming it and its code"; }
ok "a failed am set-debug-app is an error naming the package and its code"

run 1 STUB_ABI=x86_64 STUB_FORCE_STOP_EXIT=3
grep -F "am force-stop of org.mozilla.firefox failed (exit 3)" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a failed force-stop: no error naming it and its code"; }
ok "a failed am force-stop is an error naming the package and its code"

run 1 STUB_ABI=x86_64 STUB_DEBUG_APP=com.example.other
grep -F "the debug app is 'com.example.other', not org.mozilla.firefox" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a debug app read back as another package: no error naming both"; }
ok "a debug app that reads back as another package is an error naming it"

run 1 STUB_ABI=x86_64 STUB_CONFIG_OUT="prefs:"
grep -F "the GeckoView config at $config does not hold the prefs written: 'prefs:'" "$dir/err" > /dev/null || { cat "$dir/err" >&2; fail "a config read back different: no error naming the path and what came back"; }
ok "a GeckoView config that reads back different is an error naming the path and what came back"

echo "install_firefox_android_test: all cases pass"
