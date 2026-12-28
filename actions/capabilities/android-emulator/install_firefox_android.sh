#!/usr/bin/env bash
# Installs the pinned Firefox for Android into the booted emulator, for a row
# that asks for it (the row key android-emulator-firefox, the `firefox-android` input).
#
# The APK is the one tool/versions.env pins for the emulator's own ABI
# (x86_64 on a runner, arm64-v8a on an Apple silicon Mac), fetched through
# tool/fetch_verified.sh, which refuses a file whose sha256 differs from the pin.
# The package is org.mozilla.firefox.
#
# navigator.storage.persist() shows a permission prompt in Firefox for Android
# and its promise stays open until someone answers it. Firefox's own tests
# answer it through two prefs (dom.storageManager.prompt.testing and .allow),
# which GeckoView reads from /data/local/tmp/<package>-geckoview-config.yaml
# while the package is the current Android debug app. A package can be set as
# the debug app whatever its android:debuggable flag says, so this reaches the
# release APK. Firefox reads the file at every geckoview runtime start, never
# again, so the app is force-stopped after the setup.
#
# The same file sets dom.max_script_run_time to 0, which is no limit. Firefox for
# Android ends a page's script that runs too long, without asking, and the page
# stays open: a large suite that was still declaring its tests then never loads.
# package:test sets the same value for each desktop Firefox it starts
# (lib/src/runner/browser/firefox.dart), but it does not start the phone's.
#
# Install one browser per phone: tool/phone_browser.sh makes Chrome the debug app
# and then clears that setting, and a Firefox started after it ignores the file.
#
# Env: ANDROID_HOME (adb is under platform-tools).
# Overrides for the offline test (install_firefox_android_test.sh); each default
# is what a runner uses:
#   ANDROID_EMULATOR_ADB               the adb program (default $ANDROID_HOME/platform-tools/adb)
#   ANDROID_EMULATOR_SERIAL            the emulator's serial (default emulator-5554)
#   ANDROID_EMULATOR_FETCH_VERIFIED    the download program (default tool/fetch_verified.sh)
#   ANDROID_EMULATOR_FIREFOX_LIMIT     the longest the install and the Gecko prefs setup may take (block below, default 600)
#
# Exits 1 with an error line when the ABI is not one that is pinned, the
# download or its hash fails, the install does not leave the package, or the
# Gecko prefs setup is not read back from the device as written.
: "${ANDROID_EMULATOR_FIREFOX_LIMIT:=600}"   # seconds the adb install and prefs setup may take
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
source "$root/tool/versions.env"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
source "$root/tool/ci/capability_lib.sh"
source "$here/android_emulator_limits.sh"

adb="${ANDROID_EMULATOR_ADB:-${ANDROID_HOME:?ANDROID_HOME is not set}/platform-tools/adb}"
serial="${ANDROID_EMULATOR_SERIAL:-emulator-5554}"
fetch="${ANDROID_EMULATOR_FETCH_VERIFIED:-$root/tool/fetch_verified.sh}"
package=org.mozilla.firefox

die() { echo "::error::android-emulator: $*" >&2; exit 1; }

abi="$(BOUNDED_SUBJECT=android-emulator bounded_out "$ANDROID_EMULATOR_ADB_LIMIT" "$adb" -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r')"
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

BOUNDED_SUBJECT=android-emulator bounded "$ANDROID_EMULATOR_ADB_LIMIT" "$adb" -s "$serial" shell pm list packages "$package" | tr -d '\r' | grep -Fx "package:$package" > /dev/null \
  || die "the install ended without the package $package on the device"
echo "android-emulator: Firefox $FIREFOX_ANDROID_VERSION ($abi) is installed as $package"

config="/data/local/tmp/$package-geckoview-config.yaml"
prefs='prefs:
  dom.storageManager.prompt.testing: true
  dom.storageManager.prompt.testing.allow: true
  dom.max_script_run_time: 0'
printf '%s\n' "$prefs" > "$tmp/geckoview-config.yaml"

status=0
BOUNDED_SUBJECT=android-emulator bounded "$ANDROID_EMULATOR_FIREFOX_LIMIT" \
  "$adb" -s "$serial" push "$tmp/geckoview-config.yaml" "$config" > /dev/null || status=$?
[ "$status" = 0 ] || die "the GeckoView config could not be pushed to $config (exit $status)"

status=0
BOUNDED_SUBJECT=android-emulator bounded "$ANDROID_EMULATOR_FIREFOX_LIMIT" \
  "$adb" -s "$serial" shell chmod 644 "$config" > /dev/null || status=$?
[ "$status" = 0 ] || die "the GeckoView config at $config could not be made readable (exit $status)"

status=0
out="$(BOUNDED_SUBJECT=android-emulator bounded_out "$ANDROID_EMULATOR_FIREFOX_LIMIT" \
  "$adb" -s "$serial" shell am set-debug-app --persistent "$package" 2>&1)" || status=$?
[ "$status" = 0 ] || die "am set-debug-app could not make $package the debug app (exit $status): $out"

# A running Firefox would keep the prefs it started with, so the app is
# stopped before anything opens the first page.
status=0
BOUNDED_SUBJECT=android-emulator bounded "$ANDROID_EMULATOR_FIREFOX_LIMIT" \
  "$adb" -s "$serial" shell am force-stop "$package" > /dev/null || status=$?
[ "$status" = 0 ] || die "am force-stop of $package failed (exit $status)"

status=0
debug_app="$(BOUNDED_SUBJECT=android-emulator bounded_out "$ANDROID_EMULATOR_FIREFOX_LIMIT" \
  "$adb" -s "$serial" shell settings get global debug_app 2>&1 | tr -d '\r')" || status=$?
[ "$status" = 0 ] || die "the debug app setting could not be read back (exit $status): $debug_app"
[ "$debug_app" = "$package" ] || die "the debug app is '$debug_app', not $package"

status=0
got="$(BOUNDED_SUBJECT=android-emulator bounded_out "$ANDROID_EMULATOR_FIREFOX_LIMIT" \
  "$adb" -s "$serial" shell cat "$config" 2>&1 | tr -d '\r')" || status=$?
[ "$status" = 0 ] || die "the GeckoView config at $config could not be read back (exit $status): $got"
[ "$got" = "$prefs" ] || die "the GeckoView config at $config does not hold the prefs written: '$got'"
echo "android-emulator: Gecko prefs at $config are read back and $package is the debug app"
