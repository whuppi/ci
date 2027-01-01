#!/usr/bin/env bash
# Checks a row's `macos-vm-system` key before any capability runs.
#
# The key names the macOS of the arm64 machine (systems.txt). A check's keys go to every
# job of its rows, so the job on a hosted Mac carries it too: a Mac runs its own macOS,
# and the key changes nothing there, which a line says. A number the table does not have
# is refused on both. On any other runner without the machine the key asks for a system
# that cannot be given, and the row is refused by the key's name.
#
# Input by environment:
#   ROW_MACOS_VM_SYSTEM   the key's value
#   ROW_MACOS_VM          the row's `macos-vm`, empty on a row outside the machine
#   RUNNER_OS             the runner's system
#
# Usage: check_system_key.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
wanted="${ROW_MACOS_VM_SYSTEM:-}"
[ -n "$wanted" ] || exit 0  # passes: the row does not carry the key

if [ -n "${ROW_MACOS_VM:-}" ]; then
  INPUTS_ARCH="$ROW_MACOS_VM" INPUTS_SYSTEM="" RESULT_FILE="" bash "$here/system_choice.sh"
elif [ "${RUNNER_OS:-}" = macOS ]; then
  INPUTS_ARCH=arm64 INPUTS_SYSTEM="" RESULT_FILE="" bash "$here/system_choice.sh" > /dev/null
  echo "macos-vm: macos-vm-system changes nothing on this Mac, which runs its own macOS"
else
  echo "::error::macos-vm: the row carries macos-vm-system: $wanted and runs on ${RUNNER_OS:-an unknown system} with no macos-vm; the key is for a row of a macOS runner or of its machine, so take it off this row" >&2
  exit 1
fi
