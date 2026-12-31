#!/usr/bin/env bash
# Gets the two halves of the arm64 machine side by side: the macOS system, straight from
# Cirrus Labs' registry, and the emulator that runs it.
#
# We store no copy of macOS for arm64. Our own archive holds only the emulator and its
# firmware; with INPUTS_IMAGE empty there is none, and the emulator is built here, which
# takes about 20 minutes on a hosted runner. An archive that is named and cannot be
# fetched is an error, never a reason to build.
#
# Input by environment:
#   MACOS_VM_SYSTEM       the system (default macos-golden-gate-xcode:27.2, with Xcode in
#                         it; macos-golden-gate-vanilla:27.2 is macOS alone)
#   MACOS_VM_SYSTEM_DIR   the folder it goes to (required)
#   MACOS_VM_IMAGE_DIR    the folder the emulator goes to (required)
#   INPUTS_IMAGE          the emulator's archive, as fetch_image.sh takes it, or empty
#
# Usage: prepare_arm64.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
system="${MACOS_VM_SYSTEM:-macos-golden-gate-xcode:27.2}"
system_dir="${MACOS_VM_SYSTEM_DIR:?prepare_arm64.sh: MACOS_VM_SYSTEM_DIR is not set}"
image_dir="${MACOS_VM_IMAGE_DIR:?prepare_arm64.sh: MACOS_VM_IMAGE_DIR is not set}"

bash "$here/pull_tart_image.sh" "$system" "$system_dir" &
pull=$!
trap 'kill "$pull" 2>/dev/null || true' EXIT

if [ -n "${INPUTS_IMAGE:-}" ]; then
  INPUTS_ARCH=arm64 bash "$here/fetch_image.sh"
else
  echo "macos-vm: no archive of the emulator is named, so it is built here (about 20 minutes)"
  bash "$here/build_arm64_emulator.sh" "$image_dir.build" "$image_dir"
  rm -rf "${image_dir:?}.build"
fi
wait "$pull" || { echo "::error::macos-vm: $system could not be pulled" >&2; exit 1; }
trap - EXIT
