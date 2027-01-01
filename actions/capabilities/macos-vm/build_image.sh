#!/usr/bin/env bash
# Builds the macOS 15 (x64) image from Apple's recovery system, with no hand on it.
#
# Each step is a script of its own, run in this order on one work folder:
#   prepare_host.sh        KVM and the packages
#   fetch_recovery.sh      the recovery system, OpenCore and the firmware
#   set_boot_timeout.sh    OpenCore starts its default entry by itself
#   install_macos.sh       the installer, from the recovery system's terminal
#   add_user.sh            the user `runner`, set up at the first start
#   install_tools.sh       the first login, the Command Line Tools, a clean shutdown
# Then the disk is written as a compressed qcow2, and the image folder gets it with
# OVMF_CODE.fd, OVMF_VARS.fd, OpenCore.qcow2, ssh_host.pub (the guest's host key) and
# arch (the word x64). A hosted runner's disk is cleared first (clear_disk.sh).
# The folder appears only when every step succeeded.
#
# MACOS_VM_XCODE_DIR may name a folder of Xcode archives (install_xcode.sh), which go
# into the image; without it the image has the Command Line Tools alone.
#
# It takes hours. The screens of every step are in <work>/shots, what the guest said in
# <work>/guest.log. It pushes nothing: pack_image.sh does, and only when asked.
#
# Usage: build_image.sh <work folder> <image folder>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 2 ] || { echo "usage: $0 <work folder> <image folder>" >&2; exit 2; }
image="$2"
mkdir -p "$1"
vm="$(cd "$1" && pwd)"
source "$here/macos_vm_lib.sh"
[ ! -e "$image" ] || vm_fail "$image is already there; give a new folder for the image"

clean_up() {
  if vm_alive; then vm_quit; fi
  # The server may have ended by itself, or never started.
  kill "$(cat "$vm/server.pid" 2>/dev/null)" 2>/dev/null || true
}
trap clean_up EXIT

if [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; then bash "$here/clear_disk.sh"; fi
bash "$here/prepare_host.sh" dmg2img
bash "$here/fetch_recovery.sh" "$vm"
bash "$here/set_boot_timeout.sh" "$vm/OpenCore.qcow2"

mkdir -p "$vm/web"
cp "$here/guest_install.sh" "$vm/web/install.sh"
cp "$here/guest_user.sh" "$vm/web/user.sh"
cp "$here/guest_first.sh" "$vm/web/first.sh"
cp "$here/guest_first.plist" "$vm/web/first.plist"
vm_serve

bash "$here/install_macos.sh" "$vm"
bash "$here/add_user.sh" "$vm"
bash "$here/install_tools.sh" "$vm"

rm -rf "$image.part"
mkdir -p "$image.part"
echo "macos-vm: compressing the disk"
qemu-img convert -O qcow2 -c -o compression_type=zstd -m 4 "$vm/disk.qcow2" "$image.part/disk.qcow2"
cp "$vm/OVMF_CODE.fd" "$vm/OVMF_VARS.fd" "$vm/OpenCore.qcow2" "$image.part/"
echo x64 > "$image.part/arch"
cp "$vm/posts/hostkey" "$image.part/ssh_host.pub"
chmod 0444 "$image.part"/*
mv "$image.part" "$image"
ls -lh "$image"
