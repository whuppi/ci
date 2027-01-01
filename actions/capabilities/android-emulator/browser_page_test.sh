#!/usr/bin/env bash
# Tests: browser_page.sh
# Proves browser_page.sh offline: a stub stands in for adb, and its `am start`
# plays the phone's browser with curl. Cases: Firefox when the row installs it,
# Chrome when the row's image holds it, no browser otherwise; a page that does
# not load fails at ANDROID_EMULATOR_PAGE_LIMIT with the whole report; the report
# alone, which asks for no page; the watch, which keeps the newest screens, goes
# on past a screen it could not save, and ends when it is killed; a phone that answers nothing; an adb that cannot
# list the packages is a failure, never a row with no browser.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/work"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

cat > "$dir/adb" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  *"am start"*)
    echo "Status: ok"
    [ -z "${NO_PAGE:-}" ] || exit 0
    url="$(printf '%s\n' "$*" | sed "s/^.*-d '\(.*\)'.*$/\1/")"
    curl -fsS --max-time 10 "$url"
    curl -fsS --max-time 10 "${url}loaded"
    for second in 1 2 3 4 5; do curl -fsS --max-time 10 "${url}frames/$second/60"; done
    ;;
  *"pm list packages"*)
    [ -z "${PM_FAILS:-}" ] || exit 1
    [ -n "${NO_CHROME:-}" ] || printf 'package:com.android.chrome\r\n' ;;
  *"getprop ro.build.version.sdk"*) echo 35 ;;
  *"dumpsys package"* | *"pm grant"*) ;;
  *"reverse tcp:"* | *"reverse --remove"* | *force-stop* | *debug-app* | *chrome-command-line*) ;;
  *)
    [ -z "${MUTE:-}" ] || { echo "no answer" >&2; exit 1; }
    case "$*" in
      *"reverse --list"*) echo "host-12 tcp:4000 tcp:4000" ;;
      *"toybox nc"*) echo "HTTP/1.0 200 OK" ;;
      *"dumpsys activity activities"*) printf 'noise\n  topResumedActivity=HomeActivity\n' ;;
      *loadavg*) echo "9.1 8.2 7.3 1/900 4000" ;;
      *meminfo*) printf 'MemTotal: 1\nMemFree: 2\nMemAvailable: 3\nBuffers: 4\n' ;;
      *screencap*)
        n="$(grep -c screencap "$CALLS")"
        [ "$n" != "${SCREEN_FAILS_AT:-0}" ] || exit 1
        echo "picture $n" ;;
      *logcat*) printf 'I Gecko: a word of the browser\nI Other: noise of the phone\n' ;;
    esac
    ;;
esac
STUB
chmod +x "$dir/adb"
# A clock whose every look is one second later, from just before midnight.
mkdir -p "$dir/bin"
cat > "$dir/bin/date" <<'STUB'
#!/usr/bin/env bash
echo x >> "$CLOCK"
n="$(wc -l < "$CLOCK" | tr -d ' ')"
if [ "$n" -le 2 ]; then echo "23595$((7 + n))"; else printf '%06d\n' "$((n - 3))"; fi
STUB
chmod +x "$dir/bin/date"

# run <expected exit> <command> [VAR=value...]
run() {
  local want="$1" cmd="$2" status=0
  shift 2
  : > "$dir/calls"
  rm -rf "${dir:?}/work/test-results"
  (cd "$dir/work" && env CALLS="$dir/calls" ANDROID_EMULATOR_ADB="$dir/adb" ANDROID_EMULATOR_PAGE_PAUSE=0.1 \
    ${@+"$@"} bash "$here/browser_page.sh" "$cmd") > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" >&2; fail "exit $status, expected $want, for: $cmd $*"; }
}

run 0 prove INPUTS_FIREFOX_ANDROID=true INPUTS_IMAGE=google_apis
has "$dir/out" "android-emulator: android-firefox loaded and drew the page after"
has "$dir/calls" "-s emulator-5554 shell am start -W -a android.intent.action.VIEW -p org.mozilla.firefox"
has "$dir/calls" "am force-stop org.mozilla.firefox"
hasnt "$dir/calls" "com.android.chrome"
ok "a row that installs Firefox has its page proved in Firefox, which is closed after it"

run 0 prove INPUTS_IMAGE=google_apis
has "$dir/out" "android-emulator: android-chrome loaded and drew the page after"
has "$dir/calls" "-p com.android.chrome"
ok "a row whose image holds Chrome has its page proved in Chrome"

for vars in INPUTS_IMAGE= "INPUTS_IMAGE=google_apis NO_CHROME=1"; do
  for cmd in prove watch report; do
    read -ra settings <<< "$vars"
    run 0 "$cmd" "${settings[@]}"
    has "$dir/out" "android-emulator: the row asks for no browser, so no page is opened"
    hasnt "$dir/calls" "am start"
    hasnt "$dir/calls" "logcat"
    hasnt "$dir/calls" "screencap"
  done
done
ok "a row with no browser opens no page and has no report, and says so"

run 1 prove INPUTS_IMAGE=google_apis PM_FAILS=1
has "$dir/out" "::error::android-emulator: adb could not list the phone's packages"
ok "an adb that cannot list the packages is a failure, never a row with no browser"

run 1 prove INPUTS_FIREFOX_ANDROID=true NO_PAGE=1 ANDROID_EMULATOR_PAGE_LIMIT=1
has "$dir/out" "::error::android-emulator: android-firefox did not show a page of this machine in"
has "$dir/out" "the browser never asked for the page"
has "$dir/out" "Status: ok"
has "$dir/out" "host-12 tcp:4000 tcp:4000"
has "$dir/out" "HTTP/1.0 200 OK"
has "$dir/out" "topResumedActivity=HomeActivity"
has "$dir/out" "9.1 8.2 7.3"
has "$dir/out" "MemAvailable: 3"
hasnt "$dir/out" "Buffers"
has "$dir/out" "Gecko: a word of the browser"
hasnt "$dir/out" "noise"
has "$dir/out" "android-emulator: the screen is in test-results/android-browser-page.png"
[ -s "$dir/work/test-results/android-browser-page.png" ] || fail "no screenshot in test-results/"
[ "$(grep -n 'logcat' "$dir/calls" | cut -d: -f1)" -lt "$(grep -n 'force-stop' "$dir/calls" | cut -d: -f1)" ] \
  || fail "the browser was closed before the report: $(cat "$dir/calls")"
ok "a page that does not load fails at the limit, with the whole report made while the browser is open"

# watch <screens to wait for> [VAR=value...]: runs the watch until the phone was
# asked for that many screens, kills it, and leaves the kept files in $dir/kept.
watch() {
  local screens="$1" pid tries=0
  shift
  : > "$dir/calls"
  : > "$dir/clock"
  rm -rf "${dir:?}/work/test-results"
  (cd "$dir/work" && exec env CALLS="$dir/calls" CLOCK="$dir/clock" PATH="$dir/bin:$PATH" ANDROID_EMULATOR_ADB="$dir/adb" \
    ANDROID_EMULATOR_SCREEN_PAUSE=0.2 INPUTS_FIREFOX_ANDROID=true ${@+"$@"} bash "$here/browser_page.sh" watch) > "$dir/out" 2>&1 &
  pid=$!
  until [ "$(grep -c screencap "$dir/calls")" -gt "$screens" ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 400 ] || { cat "$dir/out" >&2; fail "the watch did not take $screens screens"; }
    kill -0 "$pid" 2>/dev/null || { cat "$dir/out" >&2; fail "the watch ended by itself"; }
    sleep 0.05
  done
  kill "$pid"
  wait "$pid" 2>/dev/null || true
  if kill -0 "$pid" 2>/dev/null; then fail "the watch outlived its kill"; fi
}

# Six screens: 23:59:58, 23:59:59, 00:00:00 and on. The seventh was asked for, and
# may or may not have been saved when the watch was killed.
watch 6 ANDROID_EMULATOR_SCREENS_KEPT=3
kept="$(ls "$dir/work/test-results" | wc -l | tr -d ' ')"
# A kill between the save of a screen and the removal of the oldest leaves one more.
[ "$kept" = 3 ] || [ "$kept" = 4 ] || fail "$kept screens were kept, not 3: $(ls "$dir/work/test-results")"
[ -s "$dir/work/test-results/android-browser-screen-000003.png" ] || fail "the newest screen was not kept: $(ls "$dir/work/test-results")"
if compgen -G "$dir/work/test-results/*-2359*.png" > /dev/null; then fail "a screen from before midnight outlived newer ones: $(ls "$dir/work/test-results")"; fi
hasnt "$dir/calls" "am start"
ok "the watch keeps the newest screens, across midnight too, and ends when it is killed"

watch 4 SCREEN_FAILS_AT=2
has "$dir/out" "android-emulator: a screen could not be saved"
[ ! -e "$dir/work/test-results/android-browser-screen-235959.png" ] || fail "a screen that could not be taken left a file"
[ -s "$dir/work/test-results/android-browser-screen-000001.png" ] || fail "the watch took no screen after a failed one"
ok "a screen that cannot be saved is skipped, and the watch goes on"

# The report names the screens a watch left, in the order they were taken, and
# the artifact only when there is one.
report_beside_screens() {
  : > "$dir/calls"
  rm -rf "${dir:?}/work/test-results"
  mkdir -p "$dir/work/test-results"
  touch -t 202601012359.58 "$dir/work/test-results/android-browser-screen-235958.png"
  touch -t 202601020000.18 "$dir/work/test-results/android-browser-screen-000018.png"
  (cd "$dir/work" && env CALLS="$dir/calls" ANDROID_EMULATOR_ADB="$dir/adb" INPUTS_FIREFOX_ANDROID=true \
    ROW_SCREENS_ARTIFACT="$1" bash "$here/browser_page.sh" report) > "$dir/out" 2>&1 || fail "the report failed: $(cat "$dir/out")"
}
report_beside_screens "phone-screens-a row"
grep -A2 -F "the screens taken while the command ran, newest last" "$dir/out" | tail -2 > "$dir/named"
printf 'test-results/android-browser-screen-235958.png\ntest-results/android-browser-screen-000018.png\n' > "$dir/want"
cmp -s "$dir/named" "$dir/want" || { cat "$dir/out" >&2; fail "the kept screens are not named in the order they were taken"; }
has "$dir/out" "the screen is in test-results/android-browser-page.png"
has "$dir/out" "kept as the artifact phone-screens-a row of this run"
report_beside_screens ""
hasnt "$dir/out" "artifact"
ok "the report names the kept screens, newest last, and the artifact only when there is one"

run 0 report INPUTS_FIREFOX_ANDROID=true
hasnt "$dir/out" "taken while the command ran"
has "$dir/out" "Gecko: a word of the browser"
hasnt "$dir/calls" "am start"
hasnt "$dir/calls" "toybox nc"
ok "the report alone opens no page"

run 0 report INPUTS_FIREFOX_ANDROID=true MUTE=1
has "$dir/out" "android-emulator: the screen could not be saved"
has "$dir/calls" "logcat"
[ ! -e "$dir/work/test-results/android-browser-page.png" ] || fail "an empty screenshot was left"
ok "a phone that answers nothing is asked for every part of the report"

run 2 ""
has "$dir/out" "usage: browser_page.sh prove | watch | report"
ok "no command is a usage error"

echo "browser_page_test: all cases pass"
