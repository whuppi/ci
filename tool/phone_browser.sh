#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# phone_browser.sh — opens the page of a test program in a phone's browser.
#
# A package runs it through tool/ci_tool.sh at the release its workflows pin
# (docs/ARCHITECTURE.md). Edit it here, in whuppi/ci: a package holds no copy of it.
#
# `dart test` runs a suite in a browser by starting the browser's program with
# the address of its own page; the page then talks to the test program over a
# WebSocket on this machine. A phone's browser is not a program of this
# machine, so this script stands in for one: it takes the address the test program
# passes, opens it in the browser of a booted simulator or emulator, and stays
# until the test program ends it. The test program passes the address inside a small page
# of its own (`<script>location = "<address>"</script>`, a file that ends in
# redirect.html), which a phone cannot read from this machine's disk, so the
# script reads the address out of that file. The phone reaches the test program's address as it is:
# an iOS simulator shares this machine's network, and for an Android emulator
# the port is forwarded with `adb reverse`.
#
# A package names it as the program of a platform in dart_test.yaml:
#
#   define_platforms:
#     iphone-safari:
#       name: Safari on an iPhone simulator
#       extends: chrome
#       settings:
#         executable: phone_browser.sh
#         arguments: --phone=iphone-safari
#
# and runs `PATH="$PWD/tool:$PATH" dart test -p iphone-safari` with the
# simulator booted (a row's `ios-simulator: true`). The test program refuses a
# relative path for a program, so the script is named bare and found on PATH.
# `extends: chrome` only borrows how the test program starts a program; no test may
# select on the browser's name.
#
# Phones:
#   iphone-safari    Safari of the booted iOS simulator (xcrun simctl openurl)
#   android-chrome   Chrome of the booted Android emulator, which needs an image
#                    that has it (google_apis; a row's android-emulator-image)
#   android-firefox  the release Firefox of the booted Android emulator, installed
#                    by a row's android-emulator-firefox: true (package org.mozilla.firefox)
#
# An Android phone is opened in this order: `adb reverse` forwards the port of
# the address, the first-run switch is set, and the page is opened by an intent
# naming the package (`am start -a android.intent.action.VIEW -p <package> -d
# '<address>'`; the address is quoted for the device's shell, since it holds a
# `&`). Chrome shows its welcome screen to a profile that has never run, and the
# page behind it never loads; Chrome reads command-line flags from
# /data/local/tmp/chrome-command-line when it is the debug app, so the script
# writes `--disable-fre --no-first-run --no-default-browser-check` there and runs
# `am set-debug-app --persistent com.android.chrome`. Firefox loads the page
# behind its welcome screen, which covers it until someone taps through it, at
# every start. Every screenshot then shows that screen, and on some boots of the
# phone the page gets its first few animation frames and then no more, though it is
# told that it is visible. The intent therefore carries Mozilla's own switch
# for a measured run, `--ez performancetest true`. In Firefox 162.0, the pinned
# version, mobile/android/fenix/app/src/main/java/org/mozilla/fenix/automation/AutomatedLaunch.kt
# says of it: "In both cases the onboarding flow and other startup interruptions
# are disabled so drivers and measurement runs can proceed without human
# interaction." It holds on an emulator with no more conditions. Read that file
# again when the pin moves. That file also marks the welcome screen as finished,
# and Firefox holds back its usage data until then (FenixApplication.kt, one
# folder up), so at a later start it may send Mozilla what it sends for any
# user: read from the source, not observed.
#
# On Android 13 and later Chrome asks, over the middle of the page, to be let
# show notifications. The script gives Chrome that permission before it opens the
# page, and it stays after. It is Android's permission of the app, not the site's: a site
# still reads Notification.permission as "default" and has to ask the user, as
# it does without the grant.
#
# Closing force-stops the
# package, removes the forwarding and, for Chrome, takes the switch back.
#
# Env:
#   PHONE_DEVICE       the device to open the page in: the simulator's UDID for an
#                      iPhone (default booted), the emulator's serial for an Android
#                      phone (default: adb's own choice, the only device)
#   PHONE_OPEN_LIMIT   the seconds the script keeps trying to open the page
#                      (default 150: the test program gives a page 180 s to
#                      load, so a bound above it would outlast its caller and
#                      hide which failed); one call has at most 60 seconds and
#                      a retry gets only the time the limit has left
#   PHONE_OPEN_PAUSE   the seconds between two tries (default 5)
#   PHONE_CLOSE_LIMIT  the seconds each call that closes the page may take
#                      (default 60)
#
# Overrides for the offline test (tool/ci/phone_browser_test.sh); each default
# is what a machine uses:
#   PHONE_XCRUN    the xcrun program (default xcrun)
#   PHONE_ADB      the adb program (default adb)
#   PHONE_WAIT     the command that waits until the test program ends this script
#                  (default: wait for ever)
#
# Usage: phone_browser.sh --phone=<phone> [the test program's own arguments] <address or redirect.html>
# Exit: 2 for no --phone, a phone it does not know, no address among the
# arguments, or an Android phone's address with no port or a quote in it; the
# browser command's own code when it fails.
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

phone=""
url=""
for arg in "$@"; do
  case "$arg" in
    --phone=*) phone="${arg#--phone=}" ;;
    http://* | https://*) url="$arg" ;;
    *redirect.html)
      if [ -f "$arg" ]; then
        url="$(sed -n 's/^.*location = "\(http[^"]*\)".*$/\1/p' "$arg" | sed -n 1p)"
      fi
      ;;
  esac
done

[ -n "$phone" ] || { echo "phone_browser: no --phone=<phone> among the arguments" >&2; exit 2; }
[ -n "$url" ] || { echo "phone_browser: the test program passed no address" >&2; exit 2; }

# A phone that has just booted refuses its commands for a while, and one that is
# not ready can keep a command for ever, so every call to it runs under bounded,
# and a captured one under bounded_out.
source "$(cd "$(dirname "$0")" && pwd)/ci/wait_lib.sh"
export BOUNDED_SUBJECT=phone_browser

# Tries <what> until it works or PHONE_OPEN_LIMIT has passed; the last failure is
# then this script's. <what> is a function of this script; <noun> names the
# machine in what is said. A simulator or emulator that has just booted refuses
# the open command for a while (its home screen is not up yet: "Operation timed
# out"), so each try has limits of its own and the tries go on. call_limit is
# the time the next call gets: at most 60 seconds, and never past the limit.
open_until_limit() {  # noun function
  local noun="$1" what="$2" opened first=1 last=0 started=$SECONDS limit="${PHONE_OPEN_LIMIT:-150}" remaining pause
  call_limit=60
  while :; do
    remaining=$((limit - (SECONDS - started)))
    if [ "$first" = 0 ] && [ "$remaining" -le 0 ]; then
      echo "phone_browser: the $noun did not open the page in ${limit}s" >&2
      exit "$last"  # passes: the status of the last look, which did not open the page
    fi
    # Run one try even at limit 0, so its own exit code is the failure.
    if [ "$remaining" -gt 0 ] && [ "$remaining" -lt 60 ]; then call_limit="$remaining"; else call_limit=60; fi
    opened=0
    "$what" || opened=$?
    if [ "$opened" = 0 ]; then return 0; fi  # passes: the try succeeded
    first=0
    last="$opened"
    remaining=$((limit - (SECONDS - started)))
    if [ "$remaining" -le 0 ]; then
      echo "phone_browser: the $noun did not open the page in ${limit}s" >&2
      exit "$opened"  # passes: the status of the last look, which did not open the page
    fi
    echo "phone_browser: the $noun is not ready (exit $opened); trying again" >&2
    pause="${PHONE_OPEN_PAUSE:-5}"
    [ "$pause" -le "$remaining" ] || pause="$remaining"
    perl -e 'select(undef, undef, undef, shift)' "$pause"
  done
}

open_iphone() {
  bounded "$call_limit" "${PHONE_XCRUN:-xcrun}" simctl openurl "${PHONE_DEVICE:-booted}" "$url"
}

adb=("${PHONE_ADB:-adb}")
if [ -n "${PHONE_DEVICE:-}" ]; then adb+=(-s "$PHONE_DEVICE"); fi
chrome_flags=/data/local/tmp/chrome-command-line
notifications=android.permission.POST_NOTIFICATIONS
package=""
port=""
extras=()

# Lets Chrome show notifications, so that it does not ask for it over the page.
# Android has the permission from level 33 on, and a Chrome built for an older
# level does not ask for it: both are read from the phone, so a grant that fails
# is always a fault.
grant_notifications() {
  local level wanted
  level="$(bounded_out "$call_limit" "${adb[@]}" shell getprop ro.build.version.sdk | tr -d '\r')" || level=""
  case "$level" in
    "" | *[!0-9]*) echo "phone_browser: the phone's API level could not be read: '$level'" >&2; return 1 ;;
  esac
  [ "$level" -ge 33 ] || return 0  # passes: below level 33 an app needs no permission for it, and asks for none
  wanted="$(bounded_out "$call_limit" "${adb[@]}" shell dumpsys package "$package")" ||
    { echo "phone_browser: the permissions of $package could not be read" >&2; return 1; }
  case "$wanted" in
    *"$notifications"*) ;;
    *) return 0 ;;  # passes: this Chrome does not ask for the permission
  esac
  android_call "the grant of Chrome's notification permission" "${adb[@]}" shell pm grant "$package" "$notifications"
}

# One call of a try, said by name with what it printed when it fails, so a
# phone that keeps refusing shows why in the test program's browser output.
android_call() {  # what command...
  local what="$1" out status=0
  shift
  out="$(bounded_out "$call_limit" "$@" 2>&1)" || status=$?
  if [ "$status" != 0 ]; then
    echo "phone_browser: $what failed (exit $status): $out" >&2
  fi
  return "$status"
}

# One try of opening the page in an Android phone: every call is idempotent.
open_android() {
  local out status=0
  android_call "adb reverse" "${adb[@]}" reverse "tcp:$port" "tcp:$port" || return $?
  if [ "$phone" = android-chrome ]; then
    android_call "the write of Chrome's flags" "${adb[@]}" shell "echo 'chrome --disable-fre --no-first-run --no-default-browser-check' > $chrome_flags && chmod 755 $chrome_flags" || return $?
    android_call "am set-debug-app" "${adb[@]}" shell am set-debug-app --persistent "$package" || return $?
    grant_notifications || return $?
  fi
  # `am start` answers 0 for an intent it could not deliver and says why in its
  # output, so a line that starts with Error is a failure too.
  out="$(bounded_out "$call_limit" "${adb[@]}" shell am start -W -a android.intent.action.VIEW -p "$package" -d "'$url'" ${extras[@]+"${extras[@]}"} 2>&1)" || status=$?
  printf '%s\n' "$out"
  if [ "$status" = 0 ] && printf '%s\n' "$out" | grep -E '^Error' > /dev/null; then status=1; fi
  return "$status"
}

case "$phone" in
  iphone-safari)
    open_until_limit simulator open_iphone
    ;;
  android-chrome | android-firefox)
    case "$phone" in
      android-chrome) package=com.android.chrome ;;
      android-firefox) package=org.mozilla.firefox extras=(--ez performancetest true) ;;
    esac
    port="$(printf '%s\n' "$url" | sed -n 's#^https*://[^/:]*:\([0-9][0-9]*\).*$#\1#p')"
    [ -n "$port" ] || { echo "phone_browser: the address $url has no port to forward" >&2; exit 2; }
    case "$url" in
      *"'"*) echo "phone_browser: the address $url holds a quote, which the device's shell would read" >&2; exit 2 ;;
    esac
    open_until_limit emulator open_android
    ;;
  *)
    echo "phone_browser: no phone named $phone; the phones are: iphone-safari, android-chrome, android-firefox" >&2
    exit 2
    ;;
esac

# The test program ends this script when the suite is done, as it ends a
# browser, and then waits for its page to let go of the connection. A browser
# that is ended takes its page with it; a phone's browser stays open, so the
# script closes it on the way out, or the test program never ends.
close_limit="${PHONE_CLOSE_LIMIT:-60}"
close_page() {
  case "$phone" in
    iphone-safari)
      bounded "$close_limit" "${PHONE_XCRUN:-xcrun}" simctl terminate "${PHONE_DEVICE:-booted}" com.apple.mobilesafari >/dev/null 2>&1 || true
      ;;
    android-chrome | android-firefox)
      bounded "$close_limit" "${adb[@]}" shell am force-stop "$package" >/dev/null 2>&1 || true
      bounded "$close_limit" "${adb[@]}" reverse --remove "tcp:$port" >/dev/null 2>&1 || true
      if [ "$phone" = android-chrome ]; then
        bounded "$close_limit" "${adb[@]}" shell am clear-debug-app >/dev/null 2>&1 || true
        bounded "$close_limit" "${adb[@]}" shell rm -f "$chrome_flags" >/dev/null 2>&1 || true
      fi
      ;;
  esac
}

has_page="phone_browser: $phone has the page $url"
if [ -n "${PHONE_WAIT:-}" ]; then
  echo "$has_page"
  $PHONE_WAIT
  close_page
else
  # The waiting child writes nowhere, so it never holds the test program's
  # pipes open; a signal ends it and closes the page.
  tail -f /dev/null >/dev/null 2>&1 &
  waiter=$!
  trap 'kill "$waiter" 2>/dev/null || true; close_page; exit 0' TERM INT HUP  # passes: the test program ended the browser, which is its normal end
  # Said after the trap is set: who reads it may end this script at once.
  echo "$has_page"
  wait "$waiter"
fi
