#!/usr/bin/env bash
# Tests: browser_page.sh
# Proves browser_page.sh offline: a stub stands in for adb, and its `am start`
# plays the phone's browser with curl. Cases: Firefox when the row installs it,
# Chrome when the row's image holds it, no browser otherwise; a page that does
# not load fails at ANDROID_EMULATOR_PAGE_LIMIT with the whole report; the report
# alone, which asks for no page; a phone that answers nothing; an adb that cannot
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
    ;;
  *"pm list packages"*)
    [ -z "${PM_FAILS:-}" ] || exit 1
    [ -n "${NO_CHROME:-}" ] || printf 'package:com.android.chrome\r\n' ;;
  *"reverse tcp:"* | *"reverse --remove"* | *force-stop* | *debug-app* | *chrome-command-line*) ;;
  *)
    [ -z "${MUTE:-}" ] || { echo "no answer" >&2; exit 1; }
    case "$*" in
      *"reverse --list"*) echo "host-12 tcp:4000 tcp:4000" ;;
      *"toybox nc"*) echo "HTTP/1.0 200 OK" ;;
      *"dumpsys activity activities"*) printf 'noise\n  topResumedActivity=HomeActivity\n' ;;
      *loadavg*) echo "9.1 8.2 7.3 1/900 4000" ;;
      *meminfo*) printf 'MemTotal: 1\nMemFree: 2\nMemAvailable: 3\nBuffers: 4\n' ;;
      *screencap*) echo picture ;;
      *logcat*) printf 'I Gecko: a word of the browser\nI Other: noise of the phone\n' ;;
    esac
    ;;
esac
STUB
chmod +x "$dir/adb"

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
has "$dir/out" "android-emulator: android-firefox loaded the page after"
has "$dir/calls" "-s emulator-5554 shell am start -W -a android.intent.action.VIEW -p org.mozilla.firefox"
has "$dir/calls" "am force-stop org.mozilla.firefox"
hasnt "$dir/calls" "com.android.chrome"
ok "a row that installs Firefox has its page proved in Firefox, which is closed after it"

run 0 prove INPUTS_IMAGE=google_apis
has "$dir/out" "android-emulator: android-chrome loaded the page after"
has "$dir/calls" "-p com.android.chrome"
ok "a row whose image holds Chrome has its page proved in Chrome"

for vars in INPUTS_IMAGE= "INPUTS_IMAGE=google_apis NO_CHROME=1"; do
  for cmd in prove report; do
    read -ra settings <<< "$vars"
    run 0 "$cmd" "${settings[@]}"
    has "$dir/out" "android-emulator: the row asks for no browser, so no page is opened"
    hasnt "$dir/calls" "am start"
    hasnt "$dir/calls" "logcat"
  done
done
ok "a row with no browser opens no page and has no report, and says so"

run 1 prove INPUTS_IMAGE=google_apis PM_FAILS=1
has "$dir/out" "::error::android-emulator: adb could not list the phone's packages"
ok "an adb that cannot list the packages is a failure, never a row with no browser"

run 1 prove INPUTS_FIREFOX_ANDROID=true NO_PAGE=1 ANDROID_EMULATOR_PAGE_LIMIT=1
has "$dir/out" "::error::android-emulator: android-firefox did not load a page of this machine in"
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

run 0 report INPUTS_FIREFOX_ANDROID=true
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
has "$dir/out" "usage: browser_page.sh prove | report"
ok "no command is a usage error"

echo "browser_page_test: all cases pass"
