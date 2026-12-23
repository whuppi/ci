#!/usr/bin/env bash
# Checks that the Chrome and the ChromeDriver a machine has are the ones asked for.
#
# The check of the chrome capability: `make check-chrome` runs it, on a runner
# after the capability set the machine up, or on a developer's machine that has
# both. It asks each program for its version and fails unless Chrome says
# "Google Chrome for Testing <CHROME_VERSION>" and ChromeDriver says
# "ChromeDriver <CHROME_VERSION>", the pin of tool/versions.env. Chrome for
# Testing says so by name, so the runner image's own Chrome, which the
# capability replaces, does not pass. Windows' chrome.exe prints no version to a
# console, so there the check reads the product name and version of the file.
#
# It asks two paths: CHROME_EXECUTABLE, and the one `dart test` falls back to
# when that is not set, which the capability also points at the build. Either
# one that is another Chrome fails.
#
# When the row asked for a package's floor build (chrome: <major>), the pinned
# build is not what runs, so CHROME_FLOOR names that major and the check asks
# for CHROME_FLOOR_VERSION of the same pin file the capability read
# (CHROME_FLOOR_PINS) for both programs. It fails when the floor's pin does not
# begin with the major asked for and a dot.
#
# A floor from Google's Chromium snapshots (the pin file also has
# CHROME_FLOOR_POSITION, for a Chrome older than Chrome for Testing's 115) says
# "Chromium <version>" in place of the Chrome for Testing name; the check then
# asks for that, and ChromeDriver says "ChromeDriver <version>" as before.
#
# Env: CHROME_EXECUTABLE, the Chrome to ask (the capability exports it on macOS
#      and Windows; on Linux it links the system's paths, so the default there
#      is google-chrome on the PATH).
#      CHROME_FLOOR, the major of the floor build the row asked for (empty: the
#      pinned build). A row passes it as a make argument.
#      CHROME_FLOOR_PINS, the package's pin file for a floor (default
#      tool/versions.env in the folder make runs in, as the capability reads it).
#
# Overrides for the offline test (check_chrome_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   CHROME_DRIVER      the ChromeDriver to ask (default chromedriver, on PATH)
#   CHROME_DART_PATH   the path dart test falls back to (default: the one
#                      package:test names for the system)
#   CHROME_PINS        the pins file (default tool/versions.env)
#   CHROME_SYSTEM      linux, macos or windows (default: decided from uname -s;
#                      Git bash on Windows says MINGW or MSYS)
#   CHROME_POWERSHELL  the PowerShell that reads a file's version (default powershell)
#
# Usage: [CHROME_EXECUTABLE=<path>] [CHROME_FLOOR=<major>] check_chrome.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/pins.sh"
load_pins "${CHROME_PINS:-$CI_ROOT/tool/versions.env}"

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
chromedriver="${CHROME_DRIVER:-chromedriver}"

# The build to expect: the pinned one, or the floor's.
want="$CHROME_VERSION"
kind=pinned
name="Google Chrome for Testing"
floor="${CHROME_FLOOR:-}"
if [ -n "$floor" ]; then
  pins="${CHROME_FLOOR_PINS:-$PWD/tool/versions.env}"
  load_pins "$pins" || die "the floor's pin file $pins cannot be read"
  want="${CHROME_FLOOR_VERSION:-}"
  case "$want" in
    "$floor".*) ;;
    *) die "the row asks for floor $floor, $pins pins CHROME_FLOOR_VERSION=$want" ;;
  esac
  kind=floor
  # A floor from the Chromium snapshots says "Chromium <version>".
  if [ -n "${CHROME_FLOOR_POSITION:-}" ]; then name=Chromium; fi
fi

# The path package:test uses when CHROME_EXECUTABLE is not set
# (lib/src/runner/browser/default_settings.dart).
dart_path="${CHROME_DART_PATH:-}"
if [ -z "$dart_path" ]; then
  case "$system" in
    linux) dart_path=google-chrome ;;
    macos) dart_path="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" ;;
    windows) dart_path="${LOCALAPPDATA:-}/Google/Chrome/Application/chrome.exe" ;;
  esac
fi

# ask <path>: the program's name and version, checked against the build wanted.
ask() {
if [ "$system" = windows ]; then
  # The file's own product name and version: "Google Chrome for Testing" for
  # the pinned build, "Chromium" for a snapshot, as each build's resource says.
  chrome_version="$(CHROME_FILE="$(cygpath -w "$1")" "${CHROME_POWERSHELL:-powershell}" -NoProfile -NonInteractive -Command '$v = (Get-Item $env:CHROME_FILE).VersionInfo; "$($v.ProductName) $($v.ProductVersion)"' | tr -d '\r')" || die "cannot read the version of $1"
else
  # `| cat`: a program that prints nothing to a console that is not a pipe.
  chrome_version="$("$1" --version | cat)" || die "'$1 --version' failed"
fi
echo "$chrome_version"
case "$chrome_version" in
  *"$name $want"*) ;;
  *) die "Chrome${2:+ at $1} is not the $kind ${name#Google } $want: $chrome_version" ;;
esac
}
ask "$chrome"
if [ "$dart_path" != "$chrome" ]; then ask "$dart_path" other; fi

driver_version="$("$chromedriver" --version | cat)" || die "'$chromedriver --version' failed"
echo "$driver_version" | sed -n 1p
case "$driver_version" in
  *"ChromeDriver $want "*) ;;
  *) die "ChromeDriver is not the $kind $want: $(sed -n 1p <<< "$driver_version")" ;;
esac
