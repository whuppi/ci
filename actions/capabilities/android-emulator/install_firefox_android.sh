#!/usr/bin/env bash
# Installs the pinned Firefox for Android into the booted emulator, for a row
# that asks for it (the row key android-emulator-firefox, the `firefox-android` input).
#
# The APK is the one tool/versions.env pins for the emulator's own ABI
# (x86_64 on a runner, arm64-v8a on an Apple silicon Mac), fetched through
# tool/fetch_verified.sh, which refuses a file whose sha256 differs from the pin.
# The package is org.mozilla.firefox.
#
# Env: ANDROID_HOME (adb is under platform-tools).
# Overrides for the offline test (install_firefox_android_test.sh); each default
# is what a runner uses:
#   ANDROID_EMULATOR_ADB               the adb program (default $ANDROID_HOME/platform-tools/adb)
#   ANDROID_EMULATOR_SERIAL            the emulator's serial (default emulator-5554)
#   ANDROID_EMULATOR_FETCH_VERIFIED    the download program (default tool/fetch_verified.sh)
#   ANDROID_EMULATOR_FIREFOX_LIMIT     the longest the install may take (block below, default 600)
#
# Exits 1 with an error line when the ABI is not one that is pinned, the
# download or its hash fails, or the install does not leave the package.
: "${ANDROID_EMULATOR_FIREFOX_LIMIT:=600}"   # seconds the adb install may take
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
source "$root/tool/versions.env"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
source "$root/tool/ci/capability_lib.sh"

adb="${ANDROID_EMULATOR_ADB:-${ANDROID_HOME:?ANDROID_HOME is not set}/platform-tools/adb}"
serial="${ANDROID_EMULATOR_SERIAL:-emulator-5554}"
fetch="${ANDROID_EMULATOR_FETCH_VERIFIED:-$root/tool/fetch_verified.sh}"
package=org.mozilla.firefox

die() { echo "::error::android-emulator: $*" >&2; exit 1; }

abi="$("$adb" -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r')"
case "$abi" in
  x86_64) sha="$FIREFOX_ANDROID_SHA256_X86_64" ;;
  arm64-v8a) sha="$FIREFOX_ANDROID_SHA256_ARM64_V8A" ;;
  *) die "no Firefox for Android is pinned for the emulator's ABI '$abi' (x86_64 and arm64-v8a are)" ;;
esac
url="https://archive.mozilla.org/pub/fenix/releases/$FIREFOX_ANDROID_VERSION/android/fenix-$FIREFOX_ANDROID_VERSION-android-$abi/fenix-$FIREFOX_ANDROID_VERSION.multi.android-$abi.apk"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "android-emulator: fetching Firefox $FIREFOX_ANDROID_VERSION for $abi"
bash "$fetch" "$url" "$sha" "$tmp/firefox.apk" || die "Firefox $FIREFOX_ANDROID_VERSION for $abi could not be fetched and verified from $url"

# A device that does not answer can keep the install for ever, so it has a limit.
status=0
BOUNDED_SUBJECT=android-emulator bounded "$ANDROID_EMULATOR_FIREFOX_LIMIT" \
  "$adb" -s "$serial" install "$tmp/firefox.apk" || status=$?
[ "$status" = 0 ] || die "adb install of Firefox failed (exit $status)"

"$adb" -s "$serial" shell pm list packages "$package" | tr -d '\r' | grep -Fx "package:$package" > /dev/null \
  || die "the install ended without the package $package on the device"
echo "android-emulator: Firefox $FIREFOX_ANDROID_VERSION ($abi) is installed as $package"
