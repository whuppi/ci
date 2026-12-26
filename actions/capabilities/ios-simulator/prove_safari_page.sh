#!/usr/bin/env bash
# Proves that Safari of the booted simulator loads a page, before the row's command runs.
#
# `simctl bootstatus` answers that the device has booted, and on a slow Mac the
# device still refuses to open an address for minutes after that ("Simulator
# device failed to open ...: Operation timed out"). A test program gives its
# page three minutes, so its suite then fails with no test run. action.yml runs
# this script after the boot, on both of its paths: prove_page
# (tool/ci/page_lib.sh) opens a page of this Mac in Safari and waits until the
# page has run, for at most IOS_SIMULATOR_PAGE_LIMIT seconds.
#
# When the page does not load, the script fails and prints the booted devices,
# the load of the Mac and the last lines of the simulator's system log, and
# saves a screenshot as test-results/ios-simulator-page.png in the folder it
# runs in, the folder of a row's results.
#
# Env: IOS_SIMULATOR_UDID, the booted device; ROW_SCREENS_ARTIFACT as page_lib.sh
# reads it.
# Usage: prove_safari_page.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/page_lib.sh"

udid="${IOS_SIMULATOR_UDID:-}"
if [ -z "$udid" ]; then
  echo "::error::ios-simulator: IOS_SIMULATOR_UDID names no device to open a page in" >&2
  exit 1
fi

simctl() { bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl "$@"; }

# What the simulator and the Mac say when the page did not load. Each part is
# printed whether or not the one before it could be read.
report() {
  local shot=test-results/ios-simulator-page.png
  echo "::group::the booted devices and the load of the Mac"
  simctl list devices booted || true
  uptime || true
  echo "::endgroup::"
  mkdir -p test-results
  if simctl io "$udid" screenshot "$shot"; then
    echo "ios-simulator: the screen is in $shot"
    page_kept
  else
    echo "ios-simulator: the screen could not be saved" >&2
  fi
  echo "::group::the last lines of the simulator's system log"
  simctl spawn "$udid" log show --last 2m --style compact \
    --predicate '(messageType == error OR messageType == fault) AND category != "UIKBRenderingLog"' | tail -80 || true
  echo "::endgroup::"
}

export BOUNDED_SUBJECT=ios-simulator PAGE_SUBJECT=ios-simulator PHONE_DEVICE="$udid"
prove_page iphone-safari "$IOS_SIMULATOR_PAGE_LIMIT" "$IOS_SIMULATOR_PAGE_PAUSE" report
