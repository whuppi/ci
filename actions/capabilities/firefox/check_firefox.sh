#!/usr/bin/env bash
# Checks that the Firefox and the geckodriver a machine has are the ones asked for.
#
# The check of the firefox capability: `make check-firefox` runs it, on a
# runner after the capability set the machine up, or on a developer's machine
# that has both. It asks each program for its version and fails unless
# Firefox's holds FIREFOX_VERSION and geckodriver's holds
# "geckodriver <GECKODRIVER_VERSION>", the pins of tool/versions.env.
#
# When the row asked for a package's floor build (firefox: <major>), the pinned
# build is not what runs, so FIREFOX_FLOOR names that major and the check asks
# for the floor's versions instead: the capability installed
# FIREFOX_FLOOR_VERSION, and GECKODRIVER_FLOOR_VERSION when the package pins
# one (the pinned geckodriver otherwise), both read from the same pin file the
# capability read (FIREFOX_FLOOR_PINS). It fails when the floor's pin is not
# the major asked for.
#
# Env: FIREFOX_EXECUTABLE, the Firefox to ask (the capability exports it).
#      FIREFOX_FLOOR, the major of the floor build the row asked for (empty:
#      the pinned build). A row passes it as a make argument.
#      FIREFOX_FLOOR_PINS, the package's pin file for a floor (default
#      tool/versions.env in the folder make runs in, as the capability reads it).
#
# Overrides for the offline test (check_firefox_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   FIREFOX_GECKODRIVER   the geckodriver to ask (default geckodriver, on PATH)
#   FIREFOX_PINS          the pins file (default tool/versions.env)
#
# Usage: FIREFOX_EXECUTABLE=<path> [FIREFOX_FLOOR=<major>] check_firefox.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/pins.sh"
load_pins "${FIREFOX_PINS:-$CI_ROOT/tool/versions.env}"

die() {
  echo "::error::firefox: $*" >&2
  exit 1
}

firefox="${FIREFOX_EXECUTABLE:-}"
[ -n "$firefox" ] || die "FIREFOX_EXECUTABLE is not set; the firefox capability sets it, or name a Firefox yourself"
geckodriver="${FIREFOX_GECKODRIVER:-geckodriver}"

# The builds to expect: the pinned ones, or the floor's.
want_firefox="$FIREFOX_VERSION"
want_gecko="$GECKODRIVER_VERSION"
kind=pinned
floor="${FIREFOX_FLOOR:-}"
if [ -n "$floor" ]; then
  pins="${FIREFOX_FLOOR_PINS:-$PWD/tool/versions.env}"
  load_pins "$pins" || die "the floor's pin file $pins cannot be read"
  want_firefox="${FIREFOX_FLOOR_VERSION:-}"
  case "$want_firefox" in
    "$floor" | "$floor".*) ;;
    *) die "the row asks for floor $floor, $pins pins FIREFOX_FLOOR_VERSION=$want_firefox" ;;
  esac
  want_gecko="${GECKODRIVER_FLOOR_VERSION:-$GECKODRIVER_VERSION}"
  kind=floor
fi

# `| cat`: Firefox on Windows prints nothing to a console that is not a pipe.
firefox_version="$("$firefox" --version | cat)" || die "'$firefox --version' failed"
echo "$firefox_version"
case "$firefox_version" in
  *"Firefox $want_firefox"*) ;;
  *) die "Firefox is not the $kind $want_firefox: $firefox_version" ;;
esac

gecko_version="$("$geckodriver" --version | cat)" || die "'$geckodriver --version' failed"
echo "$gecko_version" | sed -n 1p
case "$gecko_version" in
  *"geckodriver $want_gecko"*) ;;
  *) die "geckodriver is not the $kind $want_gecko: $(sed -n 1p <<< "$gecko_version")" ;;
esac
