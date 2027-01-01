#!/usr/bin/env bash
# Checks that a suite of `dart test` runs in a phone's browser.
#
# The check of tool/phone_browser.sh on a real phone: `make
# check-phone-browser` runs it on a machine where the phone is booted (a row's
# `ios-simulator: true`, or `android-emulator: true` for an Android phone). It runs the one test of
# tool/ci/fixtures/phone-browser on the platform PHONE names, and fails unless
# the test passed AND the browser that ran it says it is the phone's: the test
# prints the browser's user agent, and a browser of the machine would pass the
# test just as well.
#
# On an Android phone the check first looks at the emulator: it fails, saying
# what the row lacks, when the browser's package is not installed (Chrome needs
# an image that carries it, Firefox the row's android-emulator-firefox), and it prints
# the package's version. The user agent must then hold "Android" and the
# browser's own word: "Chrome/" without "Firefox" for Chrome, "Firefox/" without
# "Chrome/" for Firefox.
#
# On an iPhone simulator of a row (IOS_SIMULATOR_UDID) it then loses a page on purpose
# and checks that its cause is named: check_lost_page.sh.
#
# Env:
#   PHONE        the platform of the fixture's dart_test.yaml (default
#                iphone-safari; android-chrome, android-firefox); x86sim-safari is
#                iphone-safari on the phone x86Sim boots
#   PHONE_DART   the Dart command, one or more words (default fvm dart)
#   PHONE_LIMIT  the seconds the whole run may take (block below, default 600)
#   PHONE_ADB    the adb command for an Android phone (default adb), and
#   PHONE_DEVICE the emulator's serial (default: adb's own choice)
#   PHONE_LOST_PAGE  for the offline test, the script that loses a page (default check_lost_page.sh)
#
# Usage: check_phone_browser.sh
: "${PHONE_LIMIT:=600}"   # seconds the whole run may take
: "${PHONE_ANSWER_LIMIT:=60}"   # seconds the phone may take for one answer, as in phone_browser.sh
set -euo pipefail

die() {
  echo "::error::phone-browser: $*" >&2
  exit 1
}

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/wait_lib.sh"
phone="${PHONE:-iphone-safari}"
# The row of ci's model for Safari on x86Sim: the same browser, on another phone.
[ "$phone" != x86sim-safari ] || phone=iphone-safari
read -ra dart <<< "${PHONE_DART:-fvm dart}"

# marker: what the user agent of the phone must hold; word: the browser's own
# word in it; not: a word that browser's agent never holds (Chrome's agent has no
# Firefox, and Firefox's has no Chrome); package: the Android package whose
# presence and version are checked before the run.
word="" not="" package="" hint=""
case "$phone" in
  iphone-safari) marker="iPhone" ;;
  android-chrome)
    marker="Android" word="Chrome/" not="Firefox"
    package=com.android.chrome
    hint="the emulator's image must carry Chrome: the row's android-emulator-image is google_apis"
    ;;
  android-firefox)
    marker="Android" word="Firefox/" not="Chrome/"
    package=org.mozilla.firefox
    hint="the row's android-emulator-firefox: true installs it"
    ;;
  *) die "no phone named $phone; the phones are: iphone-safari, android-chrome, android-firefox" ;;
esac

if [ -n "$package" ]; then
  read -ra adb <<< "${PHONE_ADB:-adb}"
  if [ -n "${PHONE_DEVICE:-}" ]; then adb+=(-s "$PHONE_DEVICE"); fi
  # A failed adb is said as such, never read as a missing package.
  packages="$(BOUNDED_SUBJECT=phone-browser bounded_out "$PHONE_ANSWER_LIMIT" "${adb[@]}" shell pm list packages "$package")" \
    || die "adb could not list the emulator's packages (${adb[*]})"
  tr -d '\r' <<< "$packages" | grep -Fx "package:$package" > /dev/null \
    || die "the emulator has no $package, so $phone cannot run; $hint"
  version="$(BOUNDED_SUBJECT=phone-browser bounded_out "$PHONE_ANSWER_LIMIT" "${adb[@]}" shell dumpsys package "$package" | tr -d '\r' | sed -n 's/^ *versionName=//p' | sed -n 1p)" || version=""
  [ -n "$version" ] || die "the version of $package could not be read from dumpsys package"
  echo "phone-browser: $package version $version"
fi

cd "$here/fixtures/phone-browser"
"${dart[@]}" pub get

status=0
# The test program finds the program of the platform by its name on PATH.
# Its output is shown as it comes, and the whole run has a limit: a page that
# never reaches the test program would otherwise hold the job to its end
# with nothing printed.
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
# A pipe, not a process substitution: the shell waits for tee, so the log is
# whole when it is read.
set +e
PATH="$here/..:$PATH" BOUNDED_SUBJECT=check-phone-browser bounded "$PHONE_LIMIT" \
  "${dart[@]}" test -p "$phone" --reporter expanded 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
set -e
out="$(cat "$log")"
if [ "$status" = 124 ]; then die "the suite did not end on $phone within ${PHONE_LIMIT}s"; fi
[ "$status" = 0 ] || die "the suite failed on $phone (exit $status)"
case "$out" in
  *"All tests passed"*) ;;
  *) die "the test program did not say the tests passed" ;;
esac
agent="$(printf '%s\n' "$out" | sed -n 's/^.*phone-browser-ua: //p' | sed -n 1p)"
[ -n "$agent" ] || die "the test printed no user agent"
case "$agent" in
  *"$marker"*) ;;
  *) die "the browser that ran the suite is not the phone's (no \"$marker\" in its user agent): $agent" ;;
esac
if [ -n "$word" ]; then
  case "$agent" in
    *"$word"*) ;;
    *) die "the browser that ran the suite is not $phone's (no \"$word\" in its user agent): $agent" ;;
  esac
  case "$agent" in
    *"$not"*) die "the browser that ran the suite is not $phone's (\"$not\" is in its user agent): $agent" ;;
  esac
fi
echo "phone-browser: $phone ran the suite: $agent"

if [ "$phone" = iphone-safari ] && [ -n "${IOS_SIMULATOR_UDID:-}" ]; then
  bash "${PHONE_LOST_PAGE:-$here/check_lost_page.sh}"
fi
