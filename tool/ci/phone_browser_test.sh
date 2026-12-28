#!/usr/bin/env bash
# Tests: tool/phone_browser.sh
#
# Covers: the address among the test program's arguments, or inside the test program's
# redirect.html, reaches the simulator's open command, on the booted device or the one PHONE_DEVICE names; the
# script then waits; a failed open command fails the script with its code; a phone
# that never answers the call that closes its page is left at the limit; on a row, each
# closed browser leaves its evidence under a number of its own, also when it is ended
# before the page has opened, and evidence that cannot be had changes nothing;
# no --phone, an unknown phone and no address are usage errors.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The stub fails its first STUB_FAIL_FIRST open commands, then answers STUB_EXIT.
cat > "$dir/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
if [ "$2" = "${STUB_HANG:-}" ]; then sleep 30; fi
if [ "$2" = openurl ] && [ -n "${STUB_FAIL_FIRST:-}" ]; then
  n=$(grep -c "^simctl openurl" "$CALLS")
  if [ "$n" -le "$STUB_FAIL_FIRST" ]; then exit 60; fi
fi
exit "${STUB_EXIT:-0}"
STUB
chmod +x "$dir/xcrun"

# run <expected exit> [VAR=value...] -- <arguments>: output in $dir/out and $dir/err.
run() {
  local want="$1"; shift
  local vars=()
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  : > "$dir/calls"
  local status=0
  env CALLS="$dir/calls" PHONE_XCRUN="$dir/xcrun" PHONE_WAIT="echo waited" ${vars[@]+"${vars[@]}"} \
    bash "$here/phone_browser.sh" "$@" > "$dir/out" 2> "$dir/err" || status=$?
  [ "$status" = "$want" ] || fail "exit $status, expected $want, for: $* ($(cat "$dir/err"))"
}

url="http://localhost:53124/abc/packages/test/src/runner/browser/static/index.html?managerUrl=ws%3A%2F%2Flocalhost%3A53124%2Fabc"

run 0 -- --user-data-dir=/tmp/x --phone=iphone-safari "$url" --disable-extensions
[ "$(sed -n 1p "$dir/calls")" = "simctl openurl booted $url" ] || fail "the open command was: $(cat "$dir/calls")"
grep -F "waited" "$dir/out" > /dev/null || fail "the script did not wait after opening"
[ "$(sed -n 2p "$dir/calls")" = "simctl terminate booted com.apple.mobilesafari" ] || fail "the page was not closed after the wait: $(cat "$dir/calls")"
ok "the test program's address opens in the booted simulator, the script waits, then closes the browser"

# The real wait: a signal ends the script, and it closes the browser first.
: > "$dir/calls"
: > "$dir/out"
env CALLS="$dir/calls" PHONE_XCRUN="$dir/xcrun" bash "$here/phone_browser.sh" --phone=iphone-safari "$url" > "$dir/out" 2> "$dir/err" &
pid=$!
tries=0
until grep -F "has the page" "$dir/out" > /dev/null 2>&1; do
  tries=$((tries + 1))
  [ "$tries" -lt 100 ] || fail "the script never said it opened the page"
  perl -e 'select(undef, undef, undef, 0.1)'
done
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
[ "$status" = 0 ] || fail "the script ended by a signal exited $status"
grep -F "simctl terminate booted com.apple.mobilesafari" "$dir/calls" > /dev/null || fail "a signal did not close the browser: $(cat "$dir/calls")"
ok "a signal ends the script, which closes the browser first"

started=$SECONDS
run 0 STUB_HANG=terminate PHONE_CLOSE_LIMIT=0.5 -- --phone=iphone-safari "$url"
[ $((SECONDS - started)) -lt 15 ] || fail "a simulator that never closed the page held the script for $((SECONDS - started)) s"
ok "a simulator that never answers the call that closes the page is left at PHONE_CLOSE_LIMIT"

run 0 PHONE_DEVICE=ABCD-1234 -- --phone=iphone-safari "$url"
[ "$(sed -n 1p "$dir/calls")" = "simctl openurl ABCD-1234 $url" ] || fail "PHONE_DEVICE did not name the device: $(cat "$dir/calls")"
ok "PHONE_DEVICE names the simulator"

mkdir -p "$dir/profile"
printf '<script>location = "%s"</script>' "$url" > "$dir/profile/redirect.html"
run 0 -- --user-data-dir="$dir/profile" "$dir/profile/redirect.html" --phone=iphone-safari
[ "$(sed -n 1p "$dir/calls")" = "simctl openurl booted $url" ] || fail "the address of the test program's own page was not read: $(cat "$dir/calls")"
ok "the address is read out of the test program's redirect.html"

run 0 STUB_FAIL_FIRST=2 PHONE_OPEN_PAUSE=0 -- --phone=iphone-safari "$url"
[ "$(grep -c "^simctl openurl" "$dir/calls")" = 3 ] || fail "a simulator that is not ready was not tried again: $(cat "$dir/calls")"
grep -F "not ready (exit 60); trying again" "$dir/err" > /dev/null || fail "a failed try is not said"
ok "the open command is tried again while the simulator is not ready"

run 7 STUB_EXIT=7 PHONE_OPEN_LIMIT=0 -- --phone=iphone-safari "$url"
! grep -F "waited" "$dir/out" > /dev/null || fail "the script waited after a failed open"
grep -F "did not open the page in 0s" "$dir/err" > /dev/null || fail "the limit is not said"
ok "an open command that fails past the limit fails the script with its code"

started=$SECONDS
run 7 STUB_EXIT=7 PHONE_OPEN_LIMIT=1 PHONE_OPEN_PAUSE=30 -- --phone=iphone-safari "$url"
[ $((SECONDS - started)) -lt 5 ] || fail "a pause outlasted the open limit"
[ "$(grep -c "^simctl openurl" "$dir/calls")" = 1 ] || fail "a retry ran after the limit: $(cat "$dir/calls")"
ok "a pause is cut to the time left, and no retry starts past PHONE_OPEN_LIMIT"

run 2 -- "$url"
grep -F "no --phone=<phone>" "$dir/err" > /dev/null || fail "no --phone: $(cat "$dir/err")"
run 2 -- --phone=fridge "$url"
grep -F "no phone named fridge" "$dir/err" > /dev/null || fail "unknown phone: $(cat "$dir/err")"
[ ! -s "$dir/calls" ] || fail "an unknown phone ran a command"
run 2 -- --phone=iphone-safari --headless
grep -F "passed no address" "$dir/err" > /dev/null || fail "no address: $(cat "$dir/err")"
ok "no --phone, an unknown phone and no address are usage errors"

# ── Android emulator phones ─────────────────────────────────────────────
# The stub adb records its arguments. ADB_FAIL_FIRST: the first reverse calls
# fail with 9; ADB_AM_OUT and ADB_AM_EXIT: what `am start` says and answers.
# ADB_LEVEL: the phone's API level (default 35); ADB_NO_REQUEST: Chrome does not
# ask for the notification permission; ADB_GRANT_REFUSED: its grant fails.
cat > "$dir/adb" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  *"reverse tcp:"*)
    n=$(grep -c "reverse tcp:" "$CALLS")
    if [ -n "${ADB_FAIL_FIRST:-}" ] && [ "$n" -le "$ADB_FAIL_FIRST" ]; then exit 9; fi
    ;;
  *"am start"*) printf '%s\n' "${ADB_AM_OUT:-Complete}"; exit "${ADB_AM_EXIT:-0}" ;;
  *"getprop ro.build.version.sdk"*) printf '%s\r\n' "${ADB_LEVEL-35}" ;;
  *"dumpsys package"*) [ -n "${ADB_NO_REQUEST:-}" ] || echo "      android.permission.POST_NOTIFICATIONS" ;;
  *"pm grant"*) if [ -n "${ADB_GRANT_REFUSED:-}" ]; then echo "java.lang.SecurityException: not granted" >&2; exit 255; fi ;;
  *"set-debug-app"*) if [ -n "${ADB_DEBUG_REFUSED:-}" ]; then echo "java.lang.SecurityException: refused" >&2; exit 255; fi ;;
esac
exit "${ADB_EXIT:-0}"
STUB
chmod +x "$dir/adb"

flags=/data/local/tmp/chrome-command-line
chrome_write="shell echo 'chrome --disable-fre --no-first-run --no-default-browser-check' > $flags && chmod 755 $flags"
want_start() {
  printf "shell am start -W -a android.intent.action.VIEW -p %s -d '%s'" "$1" "$url"
  if [ "$1" = org.mozilla.firefox ]; then printf ' --ez performancetest true'; fi
}

arun() {  # like run, with the stub adb
  local want="$1"; shift
  run "$want" PHONE_ADB="$dir/adb" "$@"
}

grant="shell pm grant com.android.chrome android.permission.POST_NOTIFICATIONS"
arun 0 -- --user-data-dir=/tmp/x --phone=android-chrome "$url" --headless
cat > "$dir/want" <<WANT
reverse tcp:53124 tcp:53124
$chrome_write
shell am set-debug-app --persistent com.android.chrome
shell getprop ro.build.version.sdk
shell dumpsys package com.android.chrome
$grant
$(want_start com.android.chrome)
shell am force-stop com.android.chrome
reverse --remove tcp:53124
shell am clear-debug-app
shell rm -f $flags
WANT
cmp -s "$dir/calls" "$dir/want" || { diff "$dir/want" "$dir/calls" >&2 || true; fail "android-chrome: the adb calls differ"; }
grep -F "waited" "$dir/out" > /dev/null || fail "android-chrome: the script did not wait after opening"
ok "android-chrome: the port is forwarded, the first-run switch set, the page opened by an intent that names the package and quotes the address, then closed and the switch taken back"

# Chrome's notification prompt covers the page from API level 33 on.
arun 0 ADB_LEVEL=33 -- --phone=android-chrome "$url"
grep -Fx "$grant" "$dir/calls" > /dev/null || fail "level 33: the permission is not granted: $(cat "$dir/calls")"
arun 0 ADB_LEVEL=32 ADB_GRANT_REFUSED=1 -- --phone=android-chrome "$url"
if grep -F "pm grant" "$dir/calls" > /dev/null; then fail "level 32: a permission that does not exist is granted: $(cat "$dir/calls")"; fi
arun 0 ADB_NO_REQUEST=1 ADB_GRANT_REFUSED=1 -- --phone=android-chrome "$url"
if grep -F "pm grant" "$dir/calls" > /dev/null; then fail "a Chrome that asks for no permission is granted one: $(cat "$dir/calls")"; fi
ok "android-chrome: the notification permission is granted from level 33 on, to a Chrome that asks for it"
arun 255 ADB_GRANT_REFUSED=1 PHONE_OPEN_LIMIT=0 -- --phone=android-chrome "$url"
grep -F "phone_browser: the grant of Chrome's notification permission failed (exit 255): java.lang.SecurityException: not granted" "$dir/err" > /dev/null || fail "a refused grant is not named: $(cat "$dir/err")"
if grep -F "am start" "$dir/calls" > /dev/null; then fail "a refused grant still opened the page"; fi
arun 1 ADB_LEVEL= PHONE_OPEN_LIMIT=0 -- --phone=android-chrome "$url"
grep -F "the phone's API level could not be read" "$dir/err" > /dev/null || fail "an unread level is not named: $(cat "$dir/err")"
ok "android-chrome: a grant that is refused and a level that cannot be read fail by name, and no page is opened"

arun 0 -- --phone=android-firefox "$url"
cat > "$dir/want" <<WANT
reverse tcp:53124 tcp:53124
$(want_start org.mozilla.firefox)
shell am force-stop org.mozilla.firefox
reverse --remove tcp:53124
WANT
cmp -s "$dir/calls" "$dir/want" || { diff "$dir/want" "$dir/calls" >&2 || true; fail "android-firefox: the adb calls differ"; }
ok "android-firefox: the port is forwarded, the page opened in org.mozilla.firefox with the switch that skips its welcome screen, then closed"

arun 0 PHONE_DEVICE=emulator-5554 -- --phone=android-chrome "$url"
[ "$(grep -vc '^-s emulator-5554 ' "$dir/calls")" = 0 ] || fail "PHONE_DEVICE did not name the emulator in every call: $(cat "$dir/calls")"
arun 0 -- --phone=android-chrome "$url"
[ "$(grep -c '^-s ' "$dir/calls")" = 0 ] || fail "an empty PHONE_DEVICE still named a device: $(cat "$dir/calls")"
ok "PHONE_DEVICE names the emulator in every adb call, and empty names none"

mkdir -p "$dir/aprofile"
printf '<script>location = "%s"</script>' "$url" > "$dir/aprofile/redirect.html"
arun 0 -- --user-data-dir="$dir/aprofile" "$dir/aprofile/redirect.html" --phone=android-firefox
[ "$(sed -n 1p "$dir/calls")" = "reverse tcp:53124 tcp:53124" ] || fail "the port of the test program's own page was not read: $(cat "$dir/calls")"
grep -Fx "$(want_start org.mozilla.firefox)" "$dir/calls" > /dev/null || fail "the address of the test program's own page was not read: $(cat "$dir/calls")"
ok "an Android phone reads the address out of the test program's redirect.html"

arun 255 ADB_DEBUG_REFUSED=1 PHONE_OPEN_LIMIT=0 -- --phone=android-chrome "$url"
grep -F "phone_browser: am set-debug-app failed (exit 255): java.lang.SecurityException: refused" "$dir/err" > /dev/null || fail "a refused call does not say which and why: $(cat "$dir/err")"
ok "android: a call that fails is named with what it printed"

# The real wait: a signal ends the script, and it closes the browser first.
: > "$dir/calls"
: > "$dir/out"
env CALLS="$dir/calls" PHONE_ADB="$dir/adb" bash "$here/phone_browser.sh" --phone=android-chrome "$url" > "$dir/out" 2> "$dir/err" &
pid=$!
tries=0
until grep -F "has the page" "$dir/out" > /dev/null 2>&1; do
  tries=$((tries + 1))
  [ "$tries" -lt 100 ] || fail "the script never said it opened the page on android-chrome"
  perl -e 'select(undef, undef, undef, 0.1)'
done
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
[ "$status" = 0 ] || fail "the script ended by a signal exited $status on android-chrome"
grep -Fx "shell am force-stop com.android.chrome" "$dir/calls" > /dev/null || fail "a signal did not close Chrome: $(cat "$dir/calls")"
grep -Fx "reverse --remove tcp:53124" "$dir/calls" > /dev/null || fail "a signal did not remove the forwarding: $(cat "$dir/calls")"
ok "a signal ends the script, which closes Chrome and the forwarding first"

arun 0 ADB_FAIL_FIRST=2 PHONE_OPEN_PAUSE=0 -- --phone=android-firefox "$url"
[ "$(grep -c "^reverse tcp:" "$dir/calls")" = 3 ] || fail "an emulator that is not ready was not tried again: $(cat "$dir/calls")"
grep -F "the emulator is not ready (exit 9); trying again" "$dir/err" > /dev/null || fail "a failed try is not said"
ok "the open sequence is tried again while the emulator is not ready"

arun 9 ADB_FAIL_FIRST=99 PHONE_OPEN_LIMIT=0 -- --phone=android-chrome "$url"
! grep -F "waited" "$dir/out" > /dev/null || fail "the script waited after a failed open on android-chrome"
grep -F "the emulator did not open the page in 0s" "$dir/err" > /dev/null || fail "the limit is not said for an emulator"
ok "an Android open that fails past the limit fails the script with the adb code"

arun 1 ADB_AM_OUT="Error: Activity not started, unable to resolve Intent" PHONE_OPEN_LIMIT=0 -- --phone=android-firefox "$url"
grep -F "the emulator did not open the page in 0s" "$dir/err" > /dev/null || fail "an Error line of am start did not fail the open"
ok "an am start that answers 0 and says Error is a failed open"

arun 2 -- --phone=android-chrome "http://localhost/abc"
grep -F "has no port to forward" "$dir/err" > /dev/null || fail "no port: $(cat "$dir/err")"
arun 2 -- --phone=android-chrome "http://localhost:1/a'b"
grep -F "holds a quote" "$dir/err" > /dev/null || fail "a quote: $(cat "$dir/err")"
[ ! -s "$dir/calls" ] || fail "an address the script refuses still ran adb: $(cat "$dir/calls")"
ok "an Android address with no port or with a quote is a usage error before adb runs"

# ── The evidence of an iPhone's browser ─────────────────────────────────
# ps answers a Safari of the simulator, its page process, and a Safari of the Mac.
cat > "$dir/ps" <<'STUB'
#!/usr/bin/env bash
[ -z "${PS_HANG:-}" ] || sleep 30
root="/Library/Developer/CoreSimulator/Volumes/iOS_23C54/iOS 26.2.simruntime/Contents/Resources/RuntimeRoot"
echo "  PID ELAPSED ARGS"
echo "  101   03:10 $root/Applications/MobileSafari.app/MobileSafari"
echo "  102   03:08 $root/System/com.apple.WebKit.WebContent.xpc/com.apple.WebKit.WebContent -LaunchArguments eyJ0/aA==/ -BSServiceDomains {}"
echo "  103   09:00 /Applications/Safari.app/Contents/MacOS/Safari"
STUB
chmod +x "$dir/ps"
ev="$dir/evidence"
# irun: like run, on a row with a simulator.
irun() {
  local want="$1"; shift
  run "$want" PHONE_PS="$dir/ps" IOS_SIMULATOR_EVIDENCE="$ev" PHONE_DEVICE=UDID-1 "$@"
}
irun 0 -- --phone=iphone-safari "$url"
one="$ev/ios-simulator-close-1.txt"
for word in opening opened closing; do
  grep -E "^$word [0-9]+[.][0-9]+ [0-9-]+ [0-9:]+$" "$one" > /dev/null || fail "no line '$word' with the clock: $(cat "$one")"
done
grep -Fx "101 03:10 MobileSafari" "$one" > /dev/null || fail "Safari is not among the processes: $(cat "$one")"
grep -Fx "102 03:08 com.apple.WebKit.WebContent" "$one" > /dev/null || fail "the page's process is not listed: $(cat "$one")"
if grep -E "^103 " "$one" > /dev/null; then fail "a Safari of the Mac is listed: $(cat "$one")"; fi
grep -F "load average" "$one" > /dev/null || fail "no load: $(cat "$one")"
grep -E "^took [0-9.]+ seconds$" "$one" > /dev/null || fail "the seconds are not in the file: $(cat "$one")"
grep -E "the evidence of the closed browser took [0-9.]+ seconds" "$dir/out" > /dev/null || fail "the seconds are not printed: $(cat "$dir/out")"
[ "$(sed -n 2,3p "$dir/calls")" = "simctl io UDID-1 screenshot $ev/ios-simulator-close-1.png
simctl terminate UDID-1 com.apple.mobilesafari" ] || fail "the screen is not saved before the close: $(cat "$dir/calls")"
irun 0 -- --phone=iphone-safari "$url"
[ -s "$ev/ios-simulator-close-2.txt" ] || fail "the second browser left no file of its own: $(ls "$ev")"
grep -F "ios-simulator-close-2.png" "$dir/calls" > /dev/null || fail "the second browser's screen has not its number: $(cat "$dir/calls")"
[ "$(grep -c '^closing' "$one")" = 1 ] || fail "the second browser wrote to the first one's file: $(cat "$one")"
[ ! -e "$ev/ios-simulator-open.log" ] || fail "an open that worked is in the log of failed ones"
ok "each closed browser leaves a screen, the web processes, the load and the seconds, under a number of its own"

rm -rf "$ev"
irun 0 STUB_FAIL_FIRST=2 PHONE_OPEN_PAUSE=0 -- --phone=iphone-safari "$url"
[ "$(grep -c "ios-simulator-close-1 exit 60, load" "$ev/ios-simulator-open.log")" = 2 ] || fail "the failed tries are not in the log: $(cat "$ev/ios-simulator-open.log")"
rm -rf "$ev"
irun 124 STUB_HANG=openurl PHONE_OPEN_LIMIT=1 -- --phone=iphone-safari "$url"
grep -F "no answer in 1 seconds" "$ev/ios-simulator-open.log" > /dev/null || fail "a call with no answer is not said: $(cat "$ev/ios-simulator-open.log")"
if grep -E '^opened' "$ev/ios-simulator-close-1.txt" > /dev/null; then fail "a page that never opened is said to have opened"; fi
grep -E '^closing' "$ev/ios-simulator-close-1.txt" > /dev/null || fail "an open that failed at its limit left no evidence: $(cat "$ev/ios-simulator-close-1.txt")"
ok "each open command that failed is one line of the log, with the reason, and an open that fails at its limit leaves the evidence too"

# A signal before the page has opened: the call that hangs is ended, and the evidence stays.
rm -rf "$ev"; : > "$dir/calls"
started=$SECONDS
env CALLS="$dir/calls" PHONE_XCRUN="$dir/xcrun" PHONE_PS="$dir/ps" STUB_HANG=openurl IOS_SIMULATOR_EVIDENCE="$ev" \
  bash "$here/phone_browser.sh" --phone=iphone-safari "$url" > "$dir/out" 2> "$dir/err" &
pid=$!
tries=0
until grep -F "openurl" "$dir/calls" > /dev/null 2>&1; do
  tries=$((tries + 1))
  [ "$tries" -lt 100 ] || fail "the open command was never made"
  perl -e 'select(undef, undef, undef, 0.1)'
done
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
[ "$status" = 0 ] || fail "a signal before the page had opened: exit $status ($(cat "$dir/err"))"
[ $((SECONDS - started)) -lt 15 ] || fail "a signal waited for the open command ($((SECONDS - started)) s)"
grep -Fx "101 03:10 MobileSafari" "$ev/ios-simulator-close-1.txt" > /dev/null || fail "no evidence of a phone that never connected: $(cat "$ev/ios-simulator-close-1.txt")"
grep -F "simctl terminate" "$dir/calls" > /dev/null || fail "the browser was not closed: $(cat "$dir/calls")"
ok "a signal before the page has opened ends the open command, leaves the evidence and closes the browser"

# The test program reads no more once it has what it wants: the pipe is closed when the
# browser is, and what the script says then has no reader.
rm -rf "$ev"; : > "$dir/calls"
mkfifo "$dir/pipe"
env CALLS="$dir/calls" PHONE_XCRUN="$dir/xcrun" PHONE_PS="$dir/ps" IOS_SIMULATOR_EVIDENCE="$ev" \
  bash "$here/phone_browser.sh" --phone=iphone-safari "$url" > "$dir/pipe" 2> "$dir/err" &
pid=$!
grep -m1 -F "has the page" "$dir/pipe" > /dev/null || fail "the script never said it opened the page into a pipe"
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
grep -F "simctl terminate" "$dir/calls" > /dev/null || fail "a test program that reads no more kept the browser open (exit $status): $(cat "$dir/calls")"
[ "$status" = 0 ] || fail "a test program that reads no more: exit $status"
ok "the browser is closed also when the test program reads no more"

rm -rf "$ev"
started=$SECONDS
irun 0 PS_HANG=1 STUB_HANG=io PHONE_EVIDENCE_LIMIT=1 -- --phone=iphone-safari "$url"
[ $((SECONDS - started)) -lt 15 ] || fail "the evidence was not ended at PHONE_EVIDENCE_LIMIT ($((SECONDS - started)) s)"
grep -F "simctl terminate" "$dir/calls" > /dev/null || fail "the browser was not closed: $(cat "$dir/calls")"
: > "$dir/a-file"
irun 0 IOS_SIMULATOR_EVIDENCE="$dir/a-file/folder" -- --phone=iphone-safari "$url"
grep -F "simctl terminate" "$dir/calls" > /dev/null || fail "a folder that cannot be made kept the browser open: $(cat "$dir/calls")"
rm -rf "$ev"
run 0 PHONE_PS="$dir/ps" -- --phone=iphone-safari "$url"
if grep -F "screenshot" "$dir/calls" > /dev/null; then fail "evidence was taken with no folder named: $(cat "$dir/calls")"; fi
ok "evidence that never answers ends at PHONE_EVIDENCE_LIMIT, one that cannot be written and one nobody asked for change nothing"

echo "phone_browser_test: all cases pass"
