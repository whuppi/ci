#!/usr/bin/env bash
# Refuses a row, before anything is fetched, that reclaims the runner's disk and
# boots an Android phone on that runner: on Linux the reclaim removes the runner's
# Android SDK, so nothing is left to start the phone with (adb: No such file). On
# macOS and Windows the reclaim does nothing. A phone inside the Mac
# (`android-accel: none` in a macOS virtual machine) takes the guest's tools, and
# its runner's disk may be reclaimed.
#
# Input by environment: ROW_FREE_DISK_SPACE, ROW_ANDROID_EMULATOR, ROW_ANDROID_ACCEL
# (empty or none), ROW_MACOS_VM (x64, arm64 or empty), RUNNER_OS.
#
# Usage: check_free_disk_key.sh
set -euo pipefail

[ "${ROW_FREE_DISK_SPACE:-}" = true ] || exit 0  # passes: the row reclaims no disk
[ "${ROW_ANDROID_EMULATOR:-}" = true ] || exit 0  # passes: the row boots no phone
[ "${RUNNER_OS:-}" = Linux ] || exit 0  # passes: the reclaim does nothing on this system
if [ -n "${ROW_MACOS_VM:-}" ] && [ "${ROW_ANDROID_ACCEL:-}" = none ]; then
  exit 0  # passes: the phone boots inside the Mac, with the guest's Android tools
fi
echo "::error::row: free-disk-space and android-emulator cannot both be set for a phone on a Linux runner, since the reclaim removes the Android SDK that starts it; take free-disk-space out of the row" >&2
exit 1
