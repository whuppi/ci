#!/usr/bin/env bash
# The browser of a row's Android emulator: proves that it loads a page, and says what it saw when one did not load.
#
#   browser_page.sh prove    opens a page of this machine in the browser and
#                            waits until the page has run (prove_page of
#                            tool/ci/page_lib.sh), for at most
#                            ANDROID_EMULATOR_PAGE_LIMIT seconds. A page that
#                            does not load fails, with the report below.
#   browser_page.sh watch    saves the phone's screen every
#                            ANDROID_EMULATOR_SCREEN_PAUSE seconds until it is
#                            ended, and keeps the newest
#                            ANDROID_EMULATOR_SCREENS_KEPT. emulator.sh runs it
#                            beside the row's command, since a test program
#                            closes the browser before the command ends.
#   browser_page.sh report   prints the report alone. emulator.sh asks for it
#                            when the row's command failed.
#
# `am start` answers "Status: ok" for a browser that then loads nothing, so only
# the page itself proves that the browser works.
#
# The browser is the one the row asks for: Firefox when INPUTS_FIREFOX_ANDROID is
# true, else Chrome when INPUTS_IMAGE names an image that holds it (the
# google_apis images do, and most of their rows want something else of them). A
# row with neither has no browser, and every command says so and ends.
#
# The report: the forwarded ports, the activity on the screen, the load of the
# phone and of this machine, the browser's part of the phone's log, and a
# screenshot in test-results/android-browser-page.png of the folder it runs in,
# the folder of a row's results. During `prove` it also asks for the page from
# the phone's own shell, which tells a phone that cannot reach this machine from
# a browser that does not ask.
#
# The screens of `watch` are test-results/android-browser-screen-<HHMMSS>.png,
# named by this machine's UTC time, the clock of a run's log. The report names
# those that are there.
#
# Env: ANDROID_HOME (adb is under platform-tools), INPUTS_FIREFOX_ANDROID and
# INPUTS_IMAGE as emulator.sh reads them, ROW_SCREENS_ARTIFACT as page_lib.sh
# reads it, ANDROID_EMULATOR_SCREENS_KEPT (default 4).
# Overrides for the offline test (browser_page_test.sh); each default is what a
# runner uses:
#   ANDROID_EMULATOR_ADB      the adb program (default $ANDROID_HOME/platform-tools/adb)
#   ANDROID_EMULATOR_SERIAL   the emulator's serial (default emulator-5554)
: "${ANDROID_EMULATOR_PAGE_PAUSE:=1}"     # seconds between looks for the page
: "${ANDROID_EMULATOR_SCREEN_PAUSE:=20}"  # seconds between two screens saved while the row's command runs
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/android_emulator_limits.sh"
source "$here/../../../tool/ci/page_lib.sh"
source "$here/../../../tool/ci/guard_lib.sh"
source "$here/phone_user.sh"
# A phone under a user of its own reaches the runner at the ports its user may open.
[ -z "${PHONE_USER:-}" ] || export PAGE_PORT="$PHONE_PAGE_PORT"

adb="${ANDROID_EMULATOR_ADB:-${ANDROID_HOME:?ANDROID_HOME is not set}/platform-tools/adb}"
serial="${ANDROID_EMULATOR_SERIAL:-emulator-5554}"
export BOUNDED_SUBJECT=android-emulator PAGE_SUBJECT=android-emulator

adb_() { bounded "$ANDROID_EMULATOR_ADB_LIMIT" "$adb" -s "$serial" "$@"; }
# The same call, for a caller that captures what it prints.
adb_out() { bounded_out "$ANDROID_EMULATOR_ADB_LIMIT" "$adb" -s "$serial" "$@"; }

phone=""
package=""
find_browser() {
  local packages
  if [ "${INPUTS_FIREFOX_ANDROID:-false}" = true ]; then
    phone=android-firefox package=org.mozilla.firefox
    return 0  # passes: the row names its browser
  fi
  case "${INPUTS_IMAGE:-}" in google_apis*) ;; *) return 0 ;; esac  # passes: the row asks for no image that holds a browser
  packages="$(adb_out shell pm list packages com.android.chrome)" ||
    { echo "::error::android-emulator: adb could not list the phone's packages" >&2; return 1; }
  if tr -d '\r' <<< "$packages" | grep -Fx package:com.android.chrome > /dev/null; then
    phone=android-chrome package=com.android.chrome
  fi
}

# save_screen <file>: the phone's screen, or status 1 and no file. It is renamed
# into place, so a watch that is ended leaves no half of a picture.
save_screen() {
  local part=test-results/.android-browser.part
  mkdir -p test-results
  if adb_ exec-out screencap -p > "$part" && [ -s "$part" ]; then
    mv "$part" "$1"
  else
    rm -f "$part"
    return 1
  fi
}

# watch: see the header. It runs until it is ended. The names are kept in the
# order the screens were taken, which their times do not give across midnight.
watch() {
  local kept="${ANDROID_EMULATOR_SCREENS_KEPT:-4}" shot last="" shots=()
  rm -f test-results/android-browser-screen-*.png
  while :; do
    shot="test-results/android-browser-screen-$(date -u +%H%M%S).png"
    if save_screen "$shot"; then
      # Two screens of one second are one file.
      [ "$shot" = "$last" ] || shots+=("$shot")
      last="$shot"
      while [ "${#shots[@]}" -gt "$kept" ]; do
        rm -f "${shots[0]}"
        shots=("${shots[@]:1}")
      done
    else
      echo "android-emulator: a screen could not be saved" >&2
    fi
    sleep "$ANDROID_EMULATOR_SCREEN_PAUSE"
  done
}

# What the phone says in a report, which its app can write: printed under the guard.
phone_state() {
  local port="$1"
  echo "forwarded to this machine:"
  adb_ reverse --list || true
  if [ -n "$port" ]; then
    echo "the page, asked for from the phone's shell:"
    # nc ends when its input does, so the input stays open while the answer comes.
    adb_ shell "(printf 'GET /from-the-shell HTTP/1.0\r\n\r\n'; sleep 2) | toybox nc -w 5 127.0.0.1 $port" 2>&1 | sed -n 1p || true
  fi
  echo "on the screen:"
  adb_ shell dumpsys activity activities | grep -E 'ResumedActivity' || true
  adb_ shell cat /proc/loadavg || true
  adb_ shell cat /proc/meminfo | sed -n 1,3p || true
}
phone_log() {
  adb_ logcat -d -t 4000 | grep -iE "$package|gecko|chromium *:|fenix|ActivityManager|ActivityTaskManager|lowmemorykiller|AndroidRuntime" | grep -v ' StrictMode' | tail -200 || true
}

# report [<port>]: see the header. Each part is printed whether or not the one
# before it could be read.
report() {
  local port="${1:-}" shot=test-results/android-browser-page.png screens
  echo "::group::the phone's ports, screen and load, and this machine's load"
  guarded phone_state "$port"
  uptime || true
  echo "::endgroup::"
  if save_screen "$shot"; then
    echo "android-emulator: the screen is in $shot"
  else
    rm -f "$shot"
    echo "android-emulator: the screen could not be saved" >&2
  fi
  # -tr: the newest last.
  screens="$(ls -tr test-results/android-browser-screen-*.png 2>/dev/null || true)"
  if [ -n "$screens" ]; then
    echo "android-emulator: the screens taken while the command ran, newest last (UTC times):"
    printf '%s\n' "$screens"
  fi
  if [ -n "$screens" ] || [ -s "$shot" ]; then page_kept; fi
  echo "::group::the phone's log: $package, the activity manager, memory kills and crashes"
  guarded phone_log
  echo "::endgroup::"
}

cmd="${1:-}"
case "$cmd" in prove | watch | report) ;; *) echo "usage: browser_page.sh prove | watch | report" >&2; exit 2 ;; esac
find_browser
if [ -z "$phone" ]; then
  echo "android-emulator: the row asks for no browser, so no page is opened"
  exit 0  # passes: a row with no browser has no page to prove
fi
case "$cmd" in
  prove)
    PHONE_ADB="$adb" PHONE_DEVICE="$serial" \
      prove_page "$phone" "$ANDROID_EMULATOR_PAGE_LIMIT" "$ANDROID_EMULATOR_PAGE_PAUSE" report
    ;;
  watch) watch ;;
  report) report "" ;;
esac
