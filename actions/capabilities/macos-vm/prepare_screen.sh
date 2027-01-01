#!/usr/bin/env bash
# Makes a Linux host ready to draw the arm64 machine's screen, before the system is pulled.
#
# The graphics device hands the guest's memory to the drawing library through udmabuf,
# which a hosted runner has as a module, closed to the job's user. Mesa's lavapipe draws
# on the processors. The guest's memory is shared memory, and the kernel gives it large
# pages only where a program asks (`advise`), as reims-vgpu's own setup sets it.
#
# A host with no udmabuf or no lavapipe is refused here, with that reason. For a row with
# no screen it does nothing.
#
# Input by environment: MACOS_VM_SCREEN, the level screen_level.sh decided (default none).
#
# Overrides for the offline test: MACOS_VM_UDMABUF, the device (default /dev/udmabuf), and
# MACOS_VM_ICD_DIR, which screen_lib.sh reads.
#
# Usage: prepare_screen.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/macos_vm_lib.sh"
source "$here/screen_lib.sh"
udmabuf="${MACOS_VM_UDMABUF:-/dev/udmabuf}"
if [ "${MACOS_VM_SCREEN:-none}" = none ]; then exit 0; fi  # passes: a row with no screen needs nothing drawn

bash "$here/../../../tool/ci/apt_install.sh" mesa-vulkan-drivers
if [ ! -e "$udmabuf" ]; then sudo modprobe udmabuf || true; fi  # passes: the next line refuses a host that still has none
[ -e "$udmabuf" ] || vm_fail "this machine has no $udmabuf, which the graphics device shares the guest's memory through"
if [ ! -w "$udmabuf" ]; then sudo chmod 666 "$udmabuf"; fi
echo advise | sudo tee /sys/kernel/mm/transparent_hugepage/shmem_enabled > /dev/null
icd="$(screen_icd)" || vm_fail "Mesa's lavapipe is not installed: mesa-vulkan-drivers brought no lvp_icd file"
echo "macos-vm: the screen is drawn by lavapipe ($icd)"
