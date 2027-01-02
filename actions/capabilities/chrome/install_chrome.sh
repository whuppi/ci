#!/usr/bin/env bash
# Installs the pinned Chrome for Testing and its ChromeDriver, or a floor build
# from Google's Chromium snapshots.
#
# The chrome capability's logic: action.yml only runs this script and then
# writes its fixed literals to GITHUB_ENV and GITHUB_PATH. Run it on a Linux,
# macOS or Windows (Git bash) runner, chosen by RUNNER_OS. It reads the pins
# from tool/versions.env and downloads through tool/fetch_verified.sh, both
# found from this file's own location; the download addresses come from
# tool/ci/browser_urls.sh, which the shared pins job asks too.
#
#   Linux    /opt/chrome-for-testing, links at the system Chrome's paths, the
#            runner image's Chrome removed, and an AppArmor profile for the
#            installed program where the kernel has Ubuntu's restriction
#   macOS    /Applications/Google Chrome for Testing.app, ChromeDriver in
#            /usr/local/bin, a launcher at the system Chrome's path
#   Windows  RUNNER_TEMP/chrome-for-testing, copied to the two folders where
#            dart test and ChromeDriver look for Chrome
#
# INPUTS_FLOOR names the floor a package supports, a major version such as
# 115; empty (the default) installs the pinned build. A floor reads the exact
# build and its hashes from the caller's own tool/versions.env in the working
# folder, through load_pins of this repository's tool/pins.sh (a variable of
# the environment wins):
#   CHROME_FLOOR_VERSION                 a full version, such as 115.0.5790.170
#   CHROME_FLOOR_SHA256_<PLATFORM>       the Chrome archive
#   CHROMEDRIVER_FLOOR_SHA256_<PLATFORM> the ChromeDriver archive
# <PLATFORM> is LINUX_X64, MACOS_ARM64, MACOS_X64 or WINDOWS_X64, picked by
# RUNNER_OS and RUNNER_ARCH; a machine with no build is refused by name.
# Windows on ARM64 has none of its own and runs WINDOWS_X64 under emulation.
# A floor is refused, before any download, when the version is missing or does
# not begin with "<floor>.", or when either hash for this platform is missing.
#
# A floor below 115 is not on Chrome for Testing, which publishes Chrome with
# its driver from 115 on. Its pin file then also has
#   CHROME_FLOOR_POSITION_<PLATFORM>     digits only: the platform's commit
#                                        position in Google's Chromium snapshot
#                                        storage; the unsuffixed key remains
#                                        the Linux fallback
# and the two archives come from that storage instead (the position is
# platform-specific, and must be digits).
# The version and the two hashes are pinned as above. A Chrome older than 112
# has only the old headless mode, which exits when the page has loaded unless a
# debugging port is open, so the three Chrome links then start
# <install dir>/chrome-floor-launcher, a script that adds
# --remote-debugging-port=0 and runs the build.
# On Windows the Chrome a program starts must be an .exe, so no launcher can
# add the flag there: `make check-chrome-floor` proves the build and its driver
# (the driver opens its own port), and a package whose suite runs a floor
# below 112 on Windows passes --remote-debugging-port=0 in its own
# dart_test.yaml (`override_platforms: chrome: settings: arguments:`).
#
# Result: when RESULT_FILE names a file, it gets two lines at the end,
#   executable=<path of the Chrome program; on Linux what the Chrome links
#               start, so the launcher for a floor below 112>
#   driver-dir=<folder that holds chromedriver>
# The script never writes GITHUB_ENV or GITHUB_PATH.
#
# INPUTS_PINS_FILE is the caller's pin file for a floor (the action's `pins-file`
# input; default tool/versions.env in the working folder, also when empty).
#
# Overrides for the offline test (install_chrome_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   CHROME_ROOT       a prefix put before every absolute path the script
#                     writes (/opt, /usr, /Applications, /tmp, /c); default
#                     empty
#   CHROME_AS_ROOT    the command that runs a write as root on Linux and
#                     macOS; set and empty runs it as the caller (default sudo)
#   CHROME_FETCH      the download script (default tool/fetch_verified.sh)
#   CHROME_INSTALL_LOCK_LIMIT  seconds to wait for another job's install (block below, default 600)
#   CHROME_INSTALL_LOCK_PAUSE  seconds between two looks at the lock (block below, default 2)
#
# Usage: RUNNER_OS=<Linux|macOS|Windows> RUNNER_ARCH=<X64|ARM64> [INPUTS_FLOOR=<major>] install_chrome.sh
: "${CHROME_INSTALL_LOCK_LIMIT:=600}"   # seconds to wait for another Chrome install to release the lock
: "${CHROME_INSTALL_LOCK_PAUSE:=2}"     # seconds between two looks at the lock
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/versions.env"
source "$CI_ROOT/tool/pins.sh"
source "$CI_ROOT/tool/ci/browser_urls.sh"

root="${CHROME_ROOT:-}"
as_root="$(as_root CHROME)"
fetch="${CHROME_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
floor="${INPUTS_FLOOR:-}"

case "$RUNNER_OS" in
  Linux | macOS | Windows) ;;
  *) echo "::error::chrome: Unsupported OS: $RUNNER_OS" >&2; exit 1 ;;
esac
case "$RUNNER_OS ${RUNNER_ARCH:-}" in
  "Linux X64")                     platform=LINUX_X64 ;;
  "macOS ARM64")                   platform=MACOS_ARM64 ;;
  "macOS X64")                     platform=MACOS_X64 ;;
  "Windows X64" | "Windows ARM64") platform=WINDOWS_X64 ;;
  *) echo "::error::chrome: no pinned build for $RUNNER_OS ${RUNNER_ARCH:-(no RUNNER_ARCH)}" >&2; exit 1 ;;
esac

# The build to install: the pinned one, or the caller's floor.
version="$CHROME_VERSION"
chrome_var="CHROME_SHA256_$platform"
driver_var="CHROMEDRIVER_SHA256_$platform"
position=""
if [ -n "$floor" ]; then
  load_pins "${INPUTS_PINS_FILE:-$PWD/tool/versions.env}"
  version="${CHROME_FLOOR_VERSION:-}"
  case "$version" in
    "$floor".*) ;;
    *) echo "::error::chrome: the row asks for floor $floor, tool/versions.env pins CHROME_FLOOR_VERSION=$version" >&2; exit 1 ;;
  esac
  chrome_var="CHROME_FLOOR_SHA256_$platform"
  driver_var="CHROMEDRIVER_FLOOR_SHA256_$platform"
  for var in "$chrome_var" "$driver_var"; do
    if [ -z "${!var:-}" ]; then
      echo "::error::chrome: the row asks for floor $floor, tool/versions.env pins no $var" >&2
      exit 1
    fi
  done
  position_var="CHROME_FLOOR_POSITION_$platform"
  position="${!position_var:-${CHROME_FLOOR_POSITION:-}}"
  if [ -n "$position" ]; then
    case "$position" in
      *[!0-9]*) echo "::error::chrome: tool/versions.env pins CHROME_FLOOR_POSITION=$position, which is not a whole number" >&2; exit 1 ;;
    esac
  fi
fi
chrome_sha="${!chrome_var:-}"
driver_sha="${!driver_var:-}"

# allow_sandbox <program>: Ubuntu 23.10 and later let a program make a user
# namespace only when an AppArmor profile says so, and Chrome's sandbox needs one:
# without it Chrome ends at its start with "No usable sandbox!". Ubuntu's own profile
# names Google's path alone, so ours names the installed program, as Chromium's
# documentation gives it (docs/security/apparmor-userns-restrictions.md). It allows
# that one program and switches nothing off; no profile is written where the kernel has
# no such restriction (an older system's parser does not know these words either).
allow_sandbox() {
  [ -e "$root/proc/sys/kernel/apparmor_restrict_unprivileged_userns" ] || return 0  # passes: this kernel restricts no user namespaces
  local profile="$root/etc/apparmor.d/whuppi-chrome-for-testing"
  $as_root mkdir -p "$root/etc/apparmor.d"
  printf '%s\n' \
    '# Written by whuppi/ci (actions/capabilities/chrome/install_chrome.sh).' \
    'abi <abi/4.0>,' \
    'include <tunables/global>' \
    "profile whuppi-chrome-for-testing \"$1\" flags=(unconfined) {" \
    '  userns,' \
    '  include if exists <local/whuppi-chrome-for-testing>' \
    '}' | $as_root tee "$profile" > /dev/null
  $as_root apparmor_parser -r "$profile" || { echo "::error::chrome: the AppArmor profile of $1 could not be loaded" >&2; exit 1; }
  echo "chrome: AppArmor lets $1 make the namespaces of its sandbox"
}

# Sets starter to what the links and the result name: the Chrome binary, or,
# for a snapshot build below 112, the launcher that opens a debugging port.
install_linux() {
  local chrome_dir=chrome-linux64 driver_folder=chromedriver-linux64 chrome_bin driver_bin
  if [ -n "$position" ]; then
    chrome_dir=chrome-linux
    driver_folder=chromedriver_linux64
    echo "Chromium snapshot $position: $version (pinned, verified)"
  else
    echo "Chrome for Testing: $version (pinned, verified)"
  fi
  chrome_bin="$install_dir/$chrome_dir/chrome"
  driver_bin="$install_dir/$driver_folder/chromedriver"
  starter="$chrome_bin"
  $as_root mkdir -p "$install_dir"
  bash "$fetch" "$(chrome_url "$version" "$platform" chrome "$position")" "$chrome_sha" "$root/tmp/chrome.zip"
  $as_root bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$root/tmp/chrome.zip" "$install_dir" && rm "$root/tmp/chrome.zip"
  bash "$fetch" "$(chrome_url "$version" "$platform" driver "$position")" "$driver_sha" "$root/tmp/chromedriver.zip"
  $as_root bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$root/tmp/chromedriver.zip" "$install_dir" && rm "$root/tmp/chromedriver.zip"
  $as_root chmod +x "$chrome_bin" "$driver_bin"
  allow_sandbox "$chrome_bin"
  if [ -n "$position" ] && [ "${version%%.*}" -lt 112 ]; then
    starter="$install_dir/chrome-floor-launcher"
    printf '%s\n' '#!/bin/sh' \
      '# A Chrome older than 112 has only the old headless mode, which exits when' \
      '# the page has loaded unless a debugging port is open. A test program that' \
      '# starts Chrome headless would lose it at once, so the port is opened here.' \
      "exec \"$chrome_bin\" --remote-debugging-port=0 \"\$@\"" | $as_root tee "$starter" >/dev/null
    $as_root chmod 755 "$starter"
  fi
  $as_root apt-get remove -y google-chrome-stable 2>/dev/null || true
  $as_root dpkg --purge google-chrome-stable 2>/dev/null || true
  $as_root ln -sf "$starter" "$root/usr/bin/google-chrome-stable"
  $as_root ln -sf "$starter" "$root/usr/bin/google-chrome"
  $as_root mkdir -p "$root/opt/google/chrome"
  $as_root ln -sf "$starter" "$root/opt/google/chrome/chrome"
  $as_root ln -sf "$driver_bin" "$root/usr/local/bin/chromedriver"
}

# built_for <machine> <program>: whether `file` names the machine among those
# the program is built for.
built_for() { case "$(file -b "$2" 2>/dev/null)" in *"$1"*) return 0 ;; esac; return 1; }  # passes: a predicate answers yes

# Runs in a subshell, so its lock is released when the install ends.
install_macos() {
  local app="$root/Applications/Google Chrome for Testing.app"
  local bin="$app/Contents/MacOS/Google Chrome for Testing"
  local launcher="$root/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  echo "Chrome for Testing: $version (pinned, verified)"
  # The architecture, as the archives' folders and as `file` name it.
  local mac=mac-arm64 machine=arm64
  if [ "$platform" = MACOS_X64 ]; then mac=mac-x64 machine=x86_64; fi
  # Jobs can share one machine (several runners in one VM): only one
  # installs at a time, and one that finds the pinned build in place
  # leaves it alone, since another job may be running it.
  lock="$root/tmp/whuppi-chrome-install.lock"
  if ! WAIT_SUBJECT=chrome wait_until "$CHROME_INSTALL_LOCK_LIMIT" "$CHROME_INSTALL_LOCK_PAUSE" mkdir "$lock"; then
    echo "another Chrome install held $lock for ${CHROME_INSTALL_LOCK_LIMIT} seconds" >&2
    exit 1
  fi
  # A plain variable, not a local one: the exit trap reads it after this
  # function has returned.
  trap 'rmdir "$lock"' EXIT
  local have_chrome have_driver
  have_chrome=$("$bin" --version 2>/dev/null || true)
  have_driver=$("$root/usr/local/bin/chromedriver" --version 2>/dev/null || true)
  # Not the version alone: under Rosetta an arm64 Mac runs an x86_64 build too.
  if [ "$have_chrome" = "Google Chrome for Testing $version " ] \
     && [ "${have_driver#ChromeDriver $version }" != "$have_driver" ] \
     && built_for "$machine" "$bin" && built_for "$machine" "$root/usr/local/bin/chromedriver"; then
    echo "already installed"
  else
    local work
    work=$(mktemp -d)
    bash "$fetch" "$(chrome_url "$version" "$platform" chrome "$position")" "$chrome_sha" "$work/chrome.zip"
    bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$work/chrome.zip" "$work/chrome"
    $as_root rm -rf "$app"
    if [ -n "$position" ]; then
      $as_root rm -rf "$root/Applications/Chromium.app"
      $as_root mv "$work/chrome/chrome-mac/Chromium.app" "$root/Applications/Chromium.app"
      bin="$root/Applications/Chromium.app/Contents/MacOS/Chromium"
    else
      $as_root mv "$work/chrome/chrome-$mac/Google Chrome for Testing.app" "$app"
    fi
    bash "$fetch" "$(chrome_url "$version" "$platform" driver "$position")" "$driver_sha" "$work/chromedriver.zip"
    bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$work/chromedriver.zip" "$work/driver"
    $as_root mkdir -p "$root/usr/local/bin"
    if [ -n "$position" ]; then
      $as_root mv "$work/driver/chromedriver_mac64/chromedriver" "$root/usr/local/bin/chromedriver"
    else
      $as_root mv "$work/driver/chromedriver-$mac/chromedriver" "$root/usr/local/bin/chromedriver"
    fi
    $as_root chmod +x "$root/usr/local/bin/chromedriver"
    if [ -n "$position" ]; then
      # The result's executable on macOS is this path (see the end of the
      # script), so the floor's launcher is put there: the row's target runs
      # the Chromium build through it with the debugging port open.
      floor_launcher="$root/Applications/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
      $as_root mkdir -p "$(dirname "$floor_launcher")"
      printf '%s\n' '#!/bin/sh' "exec \"$bin\" --remote-debugging-port=0 \"\$@\"" | $as_root tee "$floor_launcher" >/dev/null
      $as_root chmod +x "$floor_launcher"
    fi
    rm -rf "${work:?}"
  fi
  # dart test falls back to this path when CHROME_EXECUTABLE is not set, and a
  # hosted image has its own Chrome there, so every run makes sure of it. A
  # launcher, not a copy or a link: Chrome finds its frameworks from the path
  # it was started as. curl gives the fetched file no quarantine attribute.
  local text port=""
  if [ -n "$position" ]; then
    bin="$root/Applications/Chromium.app/Contents/MacOS/Chromium"
    if [ "${version%%.*}" -lt 112 ]; then port=" --remote-debugging-port=0"; fi
  fi
  text=$(printf '%s\n' '#!/bin/sh' "exec \"$bin\"$port \"\$@\"")
  if ! printf '%s\n' "$text" | cmp -s - "$launcher" || [ ! -x "$launcher" ]; then
    $as_root rm -rf "$root/Applications/Google Chrome.app"
    $as_root mkdir -p "$(dirname "$launcher")"
    printf '%s\n' "$text" | $as_root tee "$launcher" >/dev/null
    $as_root chmod +x "$launcher"
  fi
  "$launcher" --version
}

install_windows() {
  echo "Chrome for Testing: $version (pinned, verified)"
  mkdir -p "$install_dir"
  bash "$fetch" "$(chrome_url "$version" "$platform" chrome "$position")" "$chrome_sha" "$RUNNER_TEMP/chrome.zip"
  bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$RUNNER_TEMP/chrome.zip" "$install_dir" && rm "$RUNNER_TEMP/chrome.zip"
  bash "$fetch" "$(chrome_url "$version" "$platform" driver "$position")" "$driver_sha" "$RUNNER_TEMP/chromedriver.zip"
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
    if [ -n "$position" ]; then
      cp -r "$install_dir/chrome-win/"* "$dir/"
      cp "$install_dir/chromedriver_win32/chromedriver.exe" "$dir/"
    else
      cp -r "$install_dir/chrome-win64/"* "$dir/"
      cp "$install_dir/chromedriver-win64/chromedriver.exe" "$dir/"
    fi
  done
}

case "$RUNNER_OS" in
  Linux)
    install_dir="$root/opt/chrome-for-testing"
    driver_dir="$root/usr/local/bin"
    install_linux
    executable="$starter" ;;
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

write_result executable "$executable"
write_result driver-dir "$driver_dir"
