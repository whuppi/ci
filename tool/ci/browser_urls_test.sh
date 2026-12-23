#!/usr/bin/env bash
# Proves tool/ci/browser_urls.sh offline: the address of every platform of
# Chrome, ChromeDriver, Firefox and geckodriver for a sample version is pinned
# to the exact text, and a platform or kind the file does not know returns 1
# and prints nothing.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
source "$here/browser_urls.sh"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

is() {  # name, expected, got
  [ "$3" = "$2" ] || fail "$1: got '$3', expected '$2'"
}

cft="https://storage.googleapis.com/chrome-for-testing-public/115.0.5790.170"
is "chrome linux" "$cft/linux64/chrome-linux64.zip" "$(chrome_url 115.0.5790.170 LINUX_X64 chrome)"
is "chrome mac" "$cft/mac-arm64/chrome-mac-arm64.zip" "$(chrome_url 115.0.5790.170 MACOS_ARM64 chrome)"
is "chrome mac x64" "$cft/mac-x64/chrome-mac-x64.zip" "$(chrome_url 115.0.5790.170 MACOS_X64 chrome)"
is "chromedriver mac x64" "$cft/mac-x64/chromedriver-mac-x64.zip" "$(chrome_url 115.0.5790.170 MACOS_X64 driver)"
is "snapshot mac x64" "https://storage.googleapis.com/chromium-browser-snapshots/Mac/885263/chrome-mac.zip" "$(chrome_url 92.0.4515.0 MACOS_X64 chrome 885263)"
is "chrome windows" "$cft/win64/chrome-win64.zip" "$(chrome_url 115.0.5790.170 WINDOWS_X64 chrome)"
is "chromedriver linux" "$cft/linux64/chromedriver-linux64.zip" "$(chrome_url 115.0.5790.170 LINUX_X64 driver)"
is "chromedriver mac" "$cft/mac-arm64/chromedriver-mac-arm64.zip" "$(chrome_url 115.0.5790.170 MACOS_ARM64 driver)"
is "chromedriver windows" "$cft/win64/chromedriver-win64.zip" "$(chrome_url 115.0.5790.170 WINDOWS_X64 driver)"
ok "Chrome and ChromeDriver: the address of each platform"

snap="https://storage.googleapis.com/chromium-browser-snapshots/Linux_x64/885264"
is "snapshot chrome" "$snap/chrome-linux.zip" "$(chrome_url 92.0.4515.0 LINUX_X64 chrome 885264)"
is "snapshot chromedriver" "$snap/chromedriver_linux64.zip" "$(chrome_url 92.0.4515.0 LINUX_X64 driver 885264)"
is "snapshot mac" "https://storage.googleapis.com/chromium-browser-snapshots/Mac_Arm/885299/chrome-mac.zip" "$(chrome_url 92.0.4515.0 MACOS_ARM64 chrome 885299)"
is "snapshot mac driver" "https://storage.googleapis.com/chromium-browser-snapshots/Mac_Arm/885299/chromedriver_mac64.zip" "$(chrome_url 92.0.4515.0 MACOS_ARM64 driver 885299)"
is "snapshot windows" "https://storage.googleapis.com/chromium-browser-snapshots/Win_x64/885298/chrome-win.zip" "$(chrome_url 92.0.4515.0 WINDOWS_X64 chrome 885298)"
is "snapshot windows driver" "https://storage.googleapis.com/chromium-browser-snapshots/Win_x64/885298/chromedriver_win32.zip" "$(chrome_url 92.0.4515.0 WINDOWS_X64 driver 885298)"
got=0; out="$(chrome_url 92.0.4515.0 LINUX_X64 nothing 885264)" || got=$?
[ "$got" = 1 ] && [ -z "$out" ] || fail "a snapshot position with an unknown kind: exit $got, printed '$out'"
ok "Chromium snapshots: the addresses of all three platforms"

ff="https://archive.mozilla.org/pub/firefox/releases/126.0"
is "firefox linux 126.0" "$ff/linux-x86_64/en-US/firefox-126.0.tar.bz2" "$(firefox_url 126.0 LINUX_X64)"
rel="https://archive.mozilla.org/pub/firefox/releases"
is "firefox linux 134.0" "$rel/134.0/linux-x86_64/en-US/firefox-134.0.tar.bz2" "$(firefox_url 134.0 LINUX_X64)"
is "firefox linux 135.0" "$rel/135.0/linux-x86_64/en-US/firefox-135.0.tar.xz" "$(firefox_url 135.0 LINUX_X64)"
pinned="$(sed -n 's/^FIREFOX_VERSION="\(.*\)"$/\1/p' "$here/../versions.env" | sed -n 1p)"
case "$pinned" in
  ''|*[!0-9.]*) fail "the pinned FIREFOX_VERSION is not a plain version: '$pinned'" ;;
esac
[ "${pinned%%.*}" -ge 135 ] || fail "the pinned Firefox $pinned is below 135: the test expects .tar.xz"
is "firefox linux, the pinned $pinned" "$rel/$pinned/linux-x86_64/en-US/firefox-$pinned.tar.xz" "$(firefox_url "$pinned" LINUX_X64)"
is "firefox mac" "$ff/mac/en-US/Firefox%20126.0.dmg" "$(firefox_url 126.0 MACOS)"
is "firefox windows" "$ff/win64/en-US/Firefox%20Setup%20126.0.exe" "$(firefox_url 126.0 WINDOWS_X64)"
ok "Firefox: the address of each platform"

gd="https://github.com/mozilla/geckodriver/releases/download/v0.34.0"
is "geckodriver linux" "$gd/geckodriver-v0.34.0-linux64.tar.gz" "$(geckodriver_url 0.34.0 LINUX_X64)"
is "geckodriver mac" "$gd/geckodriver-v0.34.0-macos-aarch64.tar.gz" "$(geckodriver_url 0.34.0 MACOS_ARM64)"
is "geckodriver windows" "$gd/geckodriver-v0.34.0-win64.zip" "$(geckodriver_url 0.34.0 WINDOWS_X64)"
ok "geckodriver: the address of each platform"

out=""; got=0
out="$(chrome_url 115.0.5790.170 PLAN9 chrome)" || got=$?
[ "$got" = 1 ] && [ -z "$out" ] || fail "an unknown Chrome platform: exit $got, printed '$out'"
got=0; out="$(chrome_url 115.0.5790.170 LINUX_X64 nothing)" || got=$?
[ "$got" = 1 ] && [ -z "$out" ] || fail "an unknown Chrome kind: exit $got, printed '$out'"
got=0; out="$(firefox_url 126.0 MACOS_ARM64)" || got=$?
[ "$got" = 1 ] && [ -z "$out" ] || fail "Firefox has no MACOS_ARM64 key: exit $got, printed '$out'"
got=0; out="$(geckodriver_url 0.34.0 MACOS)" || got=$?
[ "$got" = 1 ] && [ -z "$out" ] || fail "geckodriver has no MACOS key: exit $got, printed '$out'"
ok "an unknown platform or kind returns 1 and prints nothing"
echo "browser_urls_test: all cases pass"
