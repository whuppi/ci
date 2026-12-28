#!/usr/bin/env bash
# Waits until a simulator has booted, for at most IOS_SIMULATOR_BOOT_LIMIT seconds.
#
# `simctl bootstatus -b` boots the device when it is not booted and waits until it
# is ready; unlike `simctl boot`, it also accepts a device that already runs. It has
# no limit of its own, and a device that stops halfway keeps it for ever. At the
# limit it is ended: its last lines, just above the error, say what the device
# waited on, and the booted devices and the load of the Mac follow.
#
# Exits with the status of bootstatus, 124 at the limit.
# Usage: wait_boot.sh <udid>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/mac_load.sh"
export BOUNDED_SUBJECT=ios-simulator

udid="${1:-}"
[ -n "$udid" ] || { echo "::error::ios-simulator: wait_boot.sh needs the device's udid" >&2; exit 1; }

status=0
bounded "$IOS_SIMULATOR_BOOT_LIMIT" xcrun simctl bootstatus "$udid" -b || status=$?
if [ "$status" = 124 ]; then mac_load; fi
exit "$status"  # passes: the status of bootstatus
