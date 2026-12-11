#!/usr/bin/env bash
# Checks that the Firefox and the geckodriver a machine has are the pinned ones.
#
# The check of the firefox capability: `make check-firefox` runs it, on a
# runner after the capability set the machine up, or on a developer's machine
# that has both. It asks each program for its version and fails unless
# Firefox's holds FIREFOX_VERSION and geckodriver's holds
# "geckodriver <GECKODRIVER_VERSION>", the pins of tool/versions.env.
#
# Env: FIREFOX_EXECUTABLE, the Firefox to ask (the capability exports it).
#
# Overrides for the offline test (check_firefox_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   FIREFOX_GECKODRIVER   the geckodriver to ask (default geckodriver, on PATH)
#   FIREFOX_PINS          the pins file (default tool/versions.env)
#
# Usage: FIREFOX_EXECUTABLE=<path> check_firefox.sh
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

# `| cat`: Firefox on Windows prints nothing to a console that is not a pipe.
firefox_version="$("$firefox" --version | cat)" || die "'$firefox --version' failed"
echo "$firefox_version"
case "$firefox_version" in
  *"$FIREFOX_VERSION"*) ;;
  *) die "Firefox is not the pinned $FIREFOX_VERSION: $firefox_version" ;;
esac

gecko_version="$("$geckodriver" --version | cat)" || die "'$geckodriver --version' failed"
echo "$gecko_version" | sed -n 1p
case "$gecko_version" in
  *"geckodriver $GECKODRIVER_VERSION"*) ;;
  *) die "geckodriver is not the pinned $GECKODRIVER_VERSION: $(sed -n 1p <<< "$gecko_version")" ;;
esac
