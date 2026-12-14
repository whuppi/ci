#!/usr/bin/env bash
# Tests: actions/capabilities/android-emulator/install_firefox_android.sh
# Offline: a stub adb and a stub download program stand in for the emulator and
# the network. Covers: the APK of the emulator's ABI is fetched from the
# address of the pin, with the pinned sha256 of that ABI, and installed on the
# emulator's serial; an ABI with no pin, a failed download, a failed install and
# an install that leaves no package are errors that say which.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# shellcheck source=/dev/null
source "$root/tool/versions.env"

# adb answers the ABI of STUB_ABI, records every call, fails an install when
# STUB_INSTALL_EXIT is set, and lists the package unless STUB_NO_PACKAGE is set.
cat > "$dir/adb" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  *"getprop ro.product.cpu.abi"*) printf '%s\r\n' "$STUB_ABI" ;;
  *" install "*) [ -z "${STUB_INSTALL_HANG:-}" ] || sleep 30; exit "${STUB_INSTALL_EXIT:-0}" ;;
  *"pm list packages"*) [ -n "${STUB_NO_PACKAGE:-}" ] || printf 'package:org.mozilla.firefox\r\n' ;;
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
ok "an x86_64 emulator gets the x86_64 APK, verified by its pinned hash, installed on its serial"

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

echo "install_firefox_android_test: all cases pass"
