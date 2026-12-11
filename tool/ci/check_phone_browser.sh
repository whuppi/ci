#!/usr/bin/env bash
# Checks that a suite of `dart test` runs in a phone's browser.
#
# The check of tool/phone_browser.sh on a real phone: `make
# check-phone-browser` runs it on a machine where the phone is booted (a row's
# `ios-simulator: true`). It runs the one test of
# tool/ci/fixtures/phone-browser on the platform PHONE names, and fails unless
# the test passed AND the browser that ran it says it is the phone's: the test
# prints the browser's user agent, and a browser of the machine would pass the
# test just as well.
#
# Env:
#   PHONE        the platform of the fixture's dart_test.yaml (default
#                iphone-safari)
#   PHONE_DART   the Dart command, one or more words (default fvm dart)
#   PHONE_LIMIT  the seconds the whole run may take (default 600)
#
# Usage: check_phone_browser.sh
set -euo pipefail

die() {
  echo "::error::phone-browser: $*" >&2
  exit 1
}

here="$(cd "$(dirname "$0")" && pwd)"
phone="${PHONE:-iphone-safari}"
read -ra dart <<< "${PHONE_DART:-fvm dart}"

case "$phone" in
  iphone-safari) marker="iPhone" ;;
  *) die "no phone named $phone; the phones are: iphone-safari" ;;
esac

cd "$here/fixtures/phone-browser"
"${dart[@]}" pub get

status=0
# The test program finds the program of the platform by its name on PATH.
# Its output is shown as it comes, and the whole run has a limit: a page that
# never reaches the test program would otherwise hold the job to its end
# with nothing printed.
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
limit="${PHONE_LIMIT:-600}"
PATH="$here/..:$PATH" perl -e 'alarm shift; exec @ARGV' "$limit" \
  "${dart[@]}" test -p "$phone" --reporter expanded > >(tee "$log") 2>&1 || status=$?
out="$(cat "$log")"
if [ "$status" = 142 ]; then die "the suite did not end on $phone within ${limit}s"; fi
[ "$status" = 0 ] || die "the suite failed on $phone (exit $status)"
case "$out" in
  *"All tests passed"*) ;;
  *) die "the test program did not say the tests passed" ;;
esac
agent="$(printf '%s\n' "$out" | sed -n 's/^.*phone-browser-ua: //p' | sed -n 1p)"
[ -n "$agent" ] || die "the test printed no user agent"
case "$agent" in
  *"$marker"*) echo "phone-browser: $phone ran the suite: $agent" ;;
  *) die "the browser that ran the suite is not the phone's (no \"$marker\" in its user agent): $agent" ;;
esac
