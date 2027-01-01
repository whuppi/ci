#!/usr/bin/env bash
# Checks that the Chrome a machine has opens a page and runs its script, headless.
#
# The second half of the check of the chrome capability: `make check-chrome` and
# `make check-chrome-floor` run it after check_chrome.sh, which asks for versions only and
# passes on a Chrome that cannot open anything. tool/ci/page_server.py serves a page whose
# own script asks for /loaded, and Chrome is started the way `dart test -p chrome` starts
# it (package:test, lib/src/runner/browser/chromium.dart): a file that sends the browser on
# to the page, and that package's headless flags. A Chrome that has not run the script in
# time, or that ends first, is red, with the first and the last lines of its log.
#
# Env: CHROME_EXECUTABLE, the Chrome to start (the capability exports it on macOS and
#      Windows; on Linux the default is google-chrome on the PATH).
#      CHROME_PAGE_LIMIT and CHROME_PAGE_PAUSE (block below).
#
# Overrides for the offline test (check_chrome_page_test.sh): CHROME_SYSTEM (linux, macos
# or windows, default: decided from uname -s) and CHROME_PYTHON (default python3, else
# python).
#
# Usage: [CHROME_EXECUTABLE=<path>] check_chrome_page.sh
: "${CHROME_PAGE_LIMIT:=180}"   # seconds Chrome may take to run the page's script, and the server to listen
: "${CHROME_PAGE_PAUSE:=1}"     # seconds between two looks
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"

die() {
  echo "::error::chrome: $*" >&2
  exit 1
}

system="${CHROME_SYSTEM:-}"
if [ -z "$system" ]; then
  case "$(uname -s)" in
    Linux) system=linux ;;
    Darwin) system=macos ;;
    MINGW* | MSYS* | CYGWIN*) system=windows ;;
    *) die "unsupported system: $(uname -s)" ;;
  esac
fi
chrome="${CHROME_EXECUTABLE:-}"
if [ -z "$chrome" ]; then
  [ "$system" = linux ] || die "CHROME_EXECUTABLE is not set; the chrome capability sets it, or name a Chrome yourself"
  chrome=google-chrome
fi
python="${CHROME_PYTHON:-}"
if [ -z "$python" ]; then
  if python3 -c '' > /dev/null 2>&1; then python=python3; else python=python; fi
fi

dir="$(mktemp -d)"
server="" browser=""
# end_browser: Chrome and what it started; it runs in a process group of its own.
end_browser() {
  [ -n "$browser" ] || return 0  # passes: none was started
  if [ -r "/proc/$browser/winpid" ]; then
    taskkill //F //T //PID "$(cat "/proc/$browser/winpid")" > /dev/null 2>&1 || true  # passes: it may have ended
  fi
  kill -9 -- "-$browser" 2>/dev/null || true
  wait "$browser" 2>/dev/null || true
}
finish() {
  end_browser
  if [ -n "$server" ]; then
    kill "$server" 2>/dev/null || true  # passes: it may have ended
    wait "$server" 2>/dev/null || true  # passes: ended by the line above
  fi
  rm -rf "${dir:?}" 2>/dev/null || true  # passes: on Windows a file of Chrome's may still be held
}
trap finish EXIT

: > "$dir/requests"
: > "$dir/chrome.log"
"$python" "$CI_ROOT/tool/ci/page_server.py" "$dir/requests" "$dir/port" > "$dir/server.log" 2>&1 &
server=$!
served() {
  [ -s "$dir/port" ] && return 0  # passes: the server listens
  kill -0 "$server" 2>/dev/null || return 2
  return 1
}
WAIT_SUBJECT=chrome wait_until "$CHROME_PAGE_LIMIT" "$CHROME_PAGE_PAUSE" served ||
  die "this machine could not serve a page: $(cat "$dir/server.log")"
url="http://127.0.0.1:$(tr -d '\r\n' < "$dir/port")/"

# Chrome on Windows reads Windows paths.
native() {
  if [ "$system" = windows ]; then cygpath -w "$1"; else printf '%s' "$1"; fi
}
printf '<script>location = "%s"</script>\n' "$url" > "$dir/redirect.html"

began=$SECONDS
set -m  # a process group of its own, so that every process of Chrome's ends with it
"$chrome" "--user-data-dir=$(native "$dir/profile")" "$(native "$dir/redirect.html")" \
  --enable-logging=stderr --v=0 --disable-extensions --disable-popup-blocking --bwsi --no-first-run \
  --no-default-browser-check --disable-default-apps --disable-translate --disable-dev-shm-usage \
  --disable-background-timer-throttling --disable-backgrounding-occluded-windows \
  --disable-renderer-backgrounding --disable-blink-features=TimerThrottlingForBackgroundTabs \
  --disable-features=IntensiveWakeUpThrottling --headless --disable-gpu \
  > "$dir/chrome.log" 2>&1 < /dev/null &
browser=$!
set +m

# 0 the script ran, 1 not yet, 2 Chrome has ended.
ran() {
  cut -f1 "$dir/requests" | grep -Fx -- /loaded > /dev/null && return 0  # passes: the script asked
  kill -0 "$browser" 2>/dev/null || return 2
  return 1
}
status=0
WAIT_SUBJECT=chrome wait_until "$CHROME_PAGE_LIMIT" "$CHROME_PAGE_PAUSE" ran || status=$?
if [ "$status" -eq 0 ]; then
  echo "chrome: the page's script ran after $((SECONDS - began)) s"
  exit 0  # passes: Chrome opened the page and ran its script
fi

if [ "$status" -eq 2 ]; then
  code=0
  wait "$browser" || code=$?
  why="Chrome ended with exit $code before the page's script ran"
else
  why="the page's script did not run in $CHROME_PAGE_LIMIT seconds"
fi
lines="$(grep -c '' "$dir/chrome.log" || true)"
echo "--- the first lines of Chrome's log ($lines in all)"
head -n 40 "$dir/chrome.log" | cut -c1-300
if [ "$lines" -gt 40 ]; then
  echo "--- the last lines of Chrome's log"
  tail -n 40 "$dir/chrome.log" | cut -c1-300
fi
die "$why"
