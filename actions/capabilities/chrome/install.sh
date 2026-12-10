#!/usr/bin/env bash
# Installs the pinned Chrome for Testing and its ChromeDriver.
#
# The chrome capability's logic: action.yml only runs this script and then
# writes its fixed literals to GITHUB_ENV and GITHUB_PATH. Run it on a Linux,
# macOS or Windows (Git bash) runner, chosen by RUNNER_OS. It reads the pins
# from tool/versions.env and downloads through tool/fetch_verified.sh, both
# found from this file's own location; the download addresses come from
# tool/ci/browser_urls.sh, which the shared pins job asks too.
#
#   Linux    /opt/chrome-for-testing, links at the system Chrome's paths, the
#            runner image's Chrome removed
#   macOS    /Applications/Google Chrome for Testing.app, ChromeDriver in
#            /usr/local/bin, a launcher at the system Chrome's path
#   Windows  RUNNER_TEMP/chrome-for-testing, copied to the two folders where
#            dart test and ChromeDriver look for Chrome
#
# CHROME_FLOOR names the floor a package supports, a major version such as
# 115; empty (the default) installs the pinned build. A floor reads the exact
# build and its hashes from the caller's own tool/versions.env in the working
# folder, through load_pins of this repository's tool/pins.sh (a variable of
# the environment wins):
#   CHROME_FLOOR_VERSION                 a full version, such as 115.0.5790.170
#   CHROME_FLOOR_SHA256_<PLATFORM>       the Chrome archive
#   CHROMEDRIVER_FLOOR_SHA256_<PLATFORM> the ChromeDriver archive
# <PLATFORM> is LINUX_X64, MACOS_ARM64 or WINDOWS_X64, as in the pinned keys.
# A floor is refused, before any download, when the version is missing or does
# not begin with "<floor>.", or when either hash for this platform is missing.
#
# Result: when INSTALL_RESULT names a file, it gets two lines at the end,
#   executable=<path of the Chrome program>
#   driver-dir=<folder that holds chromedriver>
# The script never writes GITHUB_ENV or GITHUB_PATH.
#
# Overrides for the offline test (install_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   CHROME_ROOT       a prefix put before every absolute path the script
#                     writes (/opt, /usr, /Applications, /tmp, /c); default
#                     empty
#   CHROME_AS_ROOT    the command that runs a write as root on Linux and
#                     macOS; set and empty runs it as the caller (default sudo)
#   CHROME_FETCH      the download script (default tool/fetch_verified.sh)
#   CHROME_PINS_FILE  the caller's pin file for a floor (default
#                     tool/versions.env in the working folder); empty or unset
#                     reads the default. The action's `pins-file` input sets it.
#
# Usage: RUNNER_OS=<Linux|macOS|Windows> [CHROME_FLOOR=<major>] install.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
CI_ROOT="$here/../../.."
source "$CI_ROOT/tool/versions.env"
source "$CI_ROOT/tool/pins.sh"
source "$CI_ROOT/tool/ci/browser_urls.sh"

root="${CHROME_ROOT:-}"
as_root="${CHROME_AS_ROOT-sudo}"
fetch="${CHROME_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
floor="${CHROME_FLOOR:-}"

case "$RUNNER_OS" in
  Linux)   platform=LINUX_X64 ;;
  macOS)   platform=MACOS_ARM64 ;;
  Windows) platform=WINDOWS_X64 ;;
  *)       echo "::error::Unsupported OS: $RUNNER_OS"; exit 1 ;;
esac

# The build to install: the pinned one, or the caller's floor.
version="$CHROME_VERSION"
chrome_var="CHROME_SHA256_$platform"
driver_var="CHROMEDRIVER_SHA256_$platform"
if [ -n "$floor" ]; then
  load_pins "${CHROME_PINS_FILE:-$PWD/tool/versions.env}"
  version="${CHROME_FLOOR_VERSION:-}"
  case "$version" in
    "$floor".*) ;;
    *) echo "chrome: the row asks for floor $floor, tool/versions.env pins CHROME_FLOOR_VERSION=$version" >&2; exit 1 ;;
  esac
  chrome_var="CHROME_FLOOR_SHA256_$platform"
  driver_var="CHROMEDRIVER_FLOOR_SHA256_$platform"
  for var in "$chrome_var" "$driver_var"; do
    if [ -z "${!var:-}" ]; then
      echo "chrome: the row asks for floor $floor, tool/versions.env pins no $var" >&2
      exit 1
    fi
  done
fi
chrome_sha="${!chrome_var:-}"
driver_sha="${!driver_var:-}"

install_linux() {
  echo "Chrome for Testing: $version (pinned, verified)"
  $as_root mkdir -p "$install_dir"
  bash "$fetch" "$(chrome_url "$version" "$platform" chrome)" "$chrome_sha" "$root/tmp/chrome.zip"
  $as_root bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$root/tmp/chrome.zip" "$install_dir" && rm "$root/tmp/chrome.zip"
  bash "$fetch" "$(chrome_url "$version" "$platform" driver)" "$driver_sha" "$root/tmp/chromedriver.zip"
  $as_root bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$root/tmp/chromedriver.zip" "$install_dir" && rm "$root/tmp/chromedriver.zip"
  $as_root chmod +x "$install_dir/chrome-linux64/chrome" "$install_dir/chromedriver-linux64/chromedriver"
  $as_root apt-get remove -y google-chrome-stable 2>/dev/null || true
  $as_root dpkg --purge google-chrome-stable 2>/dev/null || true
  $as_root ln -sf "$install_dir/chrome-linux64/chrome" "$root/usr/bin/google-chrome-stable"
  $as_root ln -sf "$install_dir/chrome-linux64/chrome" "$root/usr/bin/google-chrome"
  $as_root mkdir -p "$root/opt/google/chrome"
  $as_root ln -sf "$install_dir/chrome-linux64/chrome" "$root/opt/google/chrome/chrome"
  $as_root ln -sf "$install_dir/chromedriver-linux64/chromedriver" "$root/usr/local/bin/chromedriver"
}

# Runs in a subshell, so its lock is released when the install ends.
install_macos() {
  local app="$root/Applications/Google Chrome for Testing.app"
  local bin="$app/Contents/MacOS/Google Chrome for Testing"
  local launcher="$root/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  echo "Chrome for Testing: $version (pinned, verified)"
  # Jobs can share one machine (several runners in one VM): only one
  # installs at a time, and one that finds the pinned build in place
  # leaves it alone, since another job may be running it.
  lock="$root/tmp/whuppi-chrome-install.lock"
  local waited=0
  until mkdir "$lock" 2>/dev/null; do
    if [ "$waited" -ge 600 ]; then echo "another Chrome install held $lock for 10 minutes" >&2; exit 1; fi
    sleep 2; waited=$((waited + 2))
  done
  # A plain variable, not a local one: the exit trap reads it after this
  # function has returned.
  trap 'rmdir "$lock"' EXIT
  local have_chrome have_driver
  have_chrome=$("$bin" --version 2>/dev/null || true)
  have_driver=$("$root/usr/local/bin/chromedriver" --version 2>/dev/null || true)
  if [ "$have_chrome" = "Google Chrome for Testing $version " ] \
     && [ "${have_driver#ChromeDriver $version }" != "$have_driver" ] && [ -x "$launcher" ]; then
    echo "already installed"
  else
    local work
    work=$(mktemp -d)
    bash "$fetch" "$(chrome_url "$version" "$platform" chrome)" "$chrome_sha" "$work/chrome.zip"
    bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$work/chrome.zip" "$work/chrome"
    $as_root rm -rf "$app"
    $as_root mv "$work/chrome/chrome-mac-arm64/Google Chrome for Testing.app" "$app"
    bash "$fetch" "$(chrome_url "$version" "$platform" driver)" "$driver_sha" "$work/chromedriver.zip"
    bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$work/chromedriver.zip" "$work/driver"
    $as_root mkdir -p "$root/usr/local/bin"
    $as_root mv "$work/driver/chromedriver-mac-arm64/chromedriver" "$root/usr/local/bin/chromedriver"
    $as_root chmod +x "$root/usr/local/bin/chromedriver"
    # dart test looks for Chrome at one hardcoded path. Put a launcher
    # there that runs the pinned build from its own bundle, in place of
    # whatever Chrome the machine has (a hosted image ships its own
    # version; a bare machine has none). A launcher, not a copy or a
    # link: Chrome finds its frameworks from the path it was started as.
    $as_root rm -rf "$root/Applications/Google Chrome.app"
    $as_root mkdir -p "$(dirname "$launcher")"
    printf '%s\n' '#!/bin/sh' "exec \"$bin\" \"\$@\"" | $as_root tee "$launcher" >/dev/null
    $as_root chmod +x "$launcher"
    rm -rf "${work:?}"
  fi
  "$launcher" --version
}

install_windows() {
  echo "Chrome for Testing: $version (pinned, verified)"
  mkdir -p "$install_dir"
  bash "$fetch" "$(chrome_url "$version" "$platform" chrome)" "$chrome_sha" "$RUNNER_TEMP/chrome.zip"
  bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$RUNNER_TEMP/chrome.zip" "$install_dir" && rm "$RUNNER_TEMP/chrome.zip"
  bash "$fetch" "$(chrome_url "$version" "$platform" driver)" "$driver_sha" "$RUNNER_TEMP/chromedriver.zip"
  bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$RUNNER_TEMP/chromedriver.zip" "$install_dir" && rm "$RUNNER_TEMP/chromedriver.zip"
  # dart test and ChromeDriver look for Chrome at hardcoded paths.
  # Copy entire Chrome for Testing directory (not just exe — Chrome
  # needs its DLLs, resources, locales to launch).
  local dir
  for dir in \
    "$LOCALAPPDATA/Google/Chrome/Application" \
    "$root/c/Program Files/Google/Chrome/Application"; do
    rm -rf "$dir"
    mkdir -p "$dir"
    cp -r "$install_dir/chrome-win64/"* "$dir/"
    cp "$install_dir/chromedriver-win64/chromedriver.exe" "$dir/"
  done
}

case "$RUNNER_OS" in
  Linux)
    install_dir="$root/opt/chrome-for-testing"
    executable="$install_dir/chrome-linux64/chrome"
    driver_dir="$root/usr/local/bin"
    install_linux ;;
  macOS)
    executable="$root/Applications/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
    driver_dir="$root/usr/local/bin"
    ( install_macos ) ;;
  Windows)
    install_dir="$RUNNER_TEMP/chrome-for-testing"
    executable="$LOCALAPPDATA/Google/Chrome/Application/chrome.exe"
    driver_dir="$LOCALAPPDATA/Google/Chrome/Application"
    install_windows ;;
esac

if [ -n "${INSTALL_RESULT:-}" ]; then
  {
    echo "executable=$executable"
    echo "driver-dir=$driver_dir"
  } > "$INSTALL_RESULT"
fi
