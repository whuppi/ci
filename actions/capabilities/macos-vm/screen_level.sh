#!/usr/bin/env bash
# Decides what screen a row gets in the arm64 macOS machine, from the row's keys.
#
# The machine starts with no graphics device, and a row that draws nothing stays so: the
# device is drawn on the host's processors and takes memory from the guest.
#
#   none    no graphics device. Builds, unit tests and a headless Firefox need none
#   device  the graphics device, and nobody logged in at the screen: what a headless
#           Chrome needs, which waits for a device at its start. A row with `chrome`
#   login   the device, and the user runner logged in at the screen, with every command
#           of the row in that session: what a window needs. A row with `safari` or
#           `ios-simulator`
#
# A caller that knows better names the level itself (INPUTS_SCREEN). The x64 machine has
# its display in its image, so its level is always none.
#
# Input by environment:
#   INPUTS_ARCH          x64 or arm64 (default x64)
#   INPUTS_SCREEN        none, device or login; empty means the keys decide
#   ROW_CHROME           the row's `chrome`: true, a major version, false or empty
#   ROW_SAFARI           the row's `safari`
#   ROW_IOS_SIMULATOR    the row's `ios-simulator`
#   RESULT_FILE          when set, a file that gets level=<level>
#
# Usage: screen_level.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

on() {
  [ -n "$1" ] && [ "$1" != false ]
}

level="${INPUTS_SCREEN:-}"
case "$level" in
  none | device | login) ;;
  "")
    if on "${ROW_SAFARI:-}" || on "${ROW_IOS_SIMULATOR:-}"; then
      level=login
    elif on "${ROW_CHROME:-}"; then
      level=device
    else
      level=none
    fi ;;
  *)
    echo "::error::macos-vm: the screen is none, device or login, got '$level'" >&2
    exit 1 ;;
esac
if [ "${INPUTS_ARCH:-x64}" != arm64 ]; then level=none; fi
echo "macos-vm: the screen of this row: $level"
write_result level "$level"
