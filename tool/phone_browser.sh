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
# On a row with an iOS simulator the script leaves what tells a lost page from one
# that never opened, in the folder PHONE_EVIDENCE_DIR names. The browsers a row opens are
# numbered from 1, since a suite of several pages opens one for each:
#   ios-simulator-close-<number>.txt   when the browser was asked for, had the page and was
#                                      closed (`opening`, `opened`, `closing`, each with
#                                      the clock), the phone's web processes with their
#                                      age just before the close, the load of the Mac, and
#                                      the seconds this took
#   ios-simulator-close-<number>.png   the phone's screen at that moment
#   ios-simulator-open.log             one line for each open command that failed
# It is taken before the browser is closed, within PHONE_EVIDENCE_LIMIT seconds, and a part
# that cannot be had is left out: the script ends as it would without it.
# actions/capabilities/ios-simulator/lost_page.sh reads the files when the row failed.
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
#   PHONE_EVIDENCE_DIR the folder of the evidence, for an iPhone (default
#                      IOS_SIMULATOR_EVIDENCE, which a row with a simulator sets; empty
#                      leaves nothing)
#   PHONE_EVIDENCE_LIMIT  the seconds the evidence of one browser may take (default 10)
#
# Overrides for the offline test (tool/ci/phone_browser_test.sh); each default
# is what a machine uses:
#   PHONE_XCRUN    the xcrun program (default xcrun)
#   PHONE_ADB      the adb program (default adb)
#   PHONE_PS       the program that lists the processes (default ps)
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

# The evidence of an iPhone's browser. note_browser <word>: a line with the clock in the
# file of this browser; it claims the browser's number at the first one.
evidence_dir=""
evidence=""
if [ "$phone" = iphone-safari ]; then evidence_dir="${PHONE_EVIDENCE_DIR:-${IOS_SIMULATOR_EVIDENCE:-}}"; fi
note_browser() {
  local number=1
  [ -n "$evidence_dir" ] || return 0  # passes: nobody asked for the evidence
  if [ -z "$evidence" ]; then
    mkdir -p "$evidence_dir" 2>/dev/null || { evidence_dir=""; return 0; }  # passes: a folder that cannot be made leaves no evidence, and the page is opened all the same
    # A file is made only when it is not there, so two scripts never share a number.
    until (set -C; : > "$evidence_dir/ios-simulator-close-$number.txt") 2>/dev/null; do
      number=$((number + 1))
      [ "$number" -lt 10000 ] || { evidence_dir=""; return 0; }  # passes: a folder that takes no file leaves no evidence
    done
    evidence="$evidence_dir/ios-simulator-close-$number"
  fi
  echo "$1 $(clock_at) $(date '+%Y-%m-%d %H:%M:%S')" >> "$evidence.txt" || true
}

# What the phone still shows and runs, just before its browser is closed.
keep_evidence() {
  local begun end took
  [ -n "$evidence" ] || return 0  # passes: nobody asked for the evidence
  begun="$(clock_at)"
  end="$(clock_at "${PHONE_EVIDENCE_LIMIT:-10}")"
  note_browser closing
  {
    bounded_out "$(clock_left "$end")" "${PHONE_PS:-ps}" -Ao pid,etime,args |
      awk '/CoreSimulator/ && /MobileSafari|com[.]apple[.]WebKit/ { pid = $1; age = $2; sub(/ -.*/, ""); n = split($0, part, "/"); print pid, age, part[n] }'
    uptime
  } >> "$evidence.txt" 2>/dev/null || true
  bounded "$(clock_left "$end")" "${PHONE_XCRUN:-xcrun}" simctl io "${PHONE_DEVICE:-booted}" screenshot "$evidence.png" >/dev/null 2>&1 || true
  # In the file too: the test program shows what a browser printed only when it failed.
  took="$(awk -v b="$begun" -v n="$(clock_at)" 'BEGIN { printf "%.1f", n - b }')"
  echo "took $took seconds" >> "$evidence.txt" || true
  evidence=""
  echo "phone_browser: the evidence of the closed browser took $took seconds"
}

# One try of opening the page in an iPhone. A failure is said with simctl's own words,
# or with the limit when simctl gave no answer. The call is not captured: a signal
# reaches the trap of this script only between two commands, and a capture is one.
open_iphone() {
  local out status=0
  bounded "$call_limit" "${PHONE_XCRUN:-xcrun}" simctl openurl "${PHONE_DEVICE:-booted}" "$url" > "$open_words" 2>&1 || status=$?
  out="$(cat "$open_words")"
  if [ -n "$out" ]; then printf '%s\n' "$out" >&2; fi
  if [ "$status" != 0 ] && [ -n "$evidence" ]; then
    if [ "$status" = 124 ]; then out="no answer in $call_limit seconds"; fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') ${evidence##*/} exit $status, $(uptime | sed 's/^.*load/load/'): $(printf '%s' "$out" | tr '\n' ' ')" >> "$evidence_dir/ios-simulator-open.log" || true
  fi
  return "$status"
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

# The test program ends this script when the suite is done, as it ends a
# browser, and then waits for its page to let go of the connection. A browser
# that is ended takes its page with it; a phone's browser stays open, so the
# script closes it on the way out, or the test program never ends.
close_limit="${PHONE_CLOSE_LIMIT:-60}"
close_page() {
  case "$phone" in
    iphone-safari)
      # Never in the way of the close: without it the test program waits for ever.
      keep_evidence || true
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

# A signal ends the wait for the page, or the call that opens it, and closes the
# browser. It is set before the page is opened: a phone that never connects is ended
# then, and leaves its evidence too.
waiter=""
end_browser() {
  local child p
  # A second signal changes nothing. It is not ignored, since the calls made from here
  # would inherit that and could not be ended at their limits. The pipe is: the
  # test program may be gone, and the browser is closed all the same.
  trap : TERM INT HUP
  trap '' PIPE
  for child in $waiter $(jobs -p); do
    for p in $(_bounded_tree "$child"); do kill "$p" 2>/dev/null || true; done
  done
  close_page
  exit 0  # passes: the test program ended the browser, which is its normal end
}

case "$phone" in
  iphone-safari)
    open_words="$(mktemp "${TMPDIR:-/tmp}/phone-browser.XXXXXX")"
    # An open that failed past its limit ends the script here, with its evidence.
    trap 'keep_evidence; rm -f "$open_words"' EXIT
    note_browser opening
    trap end_browser TERM INT HUP
    open_until_limit simulator open_iphone
    note_browser opened
    trap 'rm -f "$open_words"' EXIT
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
    trap end_browser TERM INT HUP
    ;;
  *)
    echo "phone_browser: no phone named $phone; the phones are: iphone-safari, android-chrome, android-firefox" >&2
    exit 2
    ;;
esac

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
  # Said when a signal ends the script cleanly: who reads it may end this script at once.
  echo "$has_page"
  wait "$waiter"
fi
