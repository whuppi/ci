#!/usr/bin/env bash
# Checks a row's `macos-vm-screen` key before any capability runs.
#
# The key names the screen a row needs in the arm64 macOS machine when none of its other
# keys says so: a row whose target opens an app's window has no `safari` and no
# `ios-simulator`. Its value is device or login, as screen_level.sh describes them, and
# the machine's action takes it as its `screen` input, where it wins over the other keys.
#
# A check's keys go to every job of its rows, so the job on a hosted Mac carries the key
# too: a Mac has its screen, and the key changes nothing there, which a line says. On any
# other runner without the machine the key asks for a screen that cannot be given, and the
# row is refused by the key's name.
#
# Input by environment:
#   ROW_MACOS_VM_SCREEN   the key's value
#   ROW_MACOS_VM          the row's `macos-vm`, empty on a row outside the machine
#   RUNNER_OS             the runner's system
#
# Usage: check_screen_key.sh
set -euo pipefail

screen="${ROW_MACOS_VM_SCREEN:-}"
[ -n "$screen" ] || exit 0  # passes: the row does not carry the key
case "$screen" in
  device | login) ;;
  *)
    echo "::error::macos-vm: the row's macos-vm-screen is device or login, got '$screen'" >&2
    exit 1 ;;
esac
if [ -n "${ROW_MACOS_VM:-}" ]; then
  echo "macos-vm: the row asks for the screen '$screen' by macos-vm-screen"
elif [ "${RUNNER_OS:-}" = macOS ]; then
  echo "macos-vm: macos-vm-screen changes nothing on this Mac, which has its screen"
else
  echo "::error::macos-vm: the row carries macos-vm-screen: $screen and runs on ${RUNNER_OS:-an unknown system} with no macos-vm; the key is for a row of a macOS runner or of its machine, so take it off this row" >&2
  exit 1
fi
