#!/usr/bin/env bash
# Builds the arm64 image: the emulator, an installed macOS, and the user `runner` in it.
#
# build_arm64_emulator.sh makes the files. Then the system is started once in the
# emulator, as the user `admin` the fetched system has; guest_arm64_user.sh makes
# `runner`, and the system shuts down. The image folder then holds what image_files
# lists for arm64, and appears only when every step succeeded.
#
# The guest's host key is read by ssh-keyscan from 127.0.0.1, where only this machine's
# qemu listens; from then on every connection checks it.
#
# It pushes nothing: pack_image.sh does, and only when asked. The emulation is slow:
# set MACOS_VM_LOGIN_LIMIT, MACOS_VM_TRY_LIMIT and MACOS_VM_END_LIMIT for it.
#
# Usage: build_arm64_image.sh <work folder> <image folder>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 2 ] || { echo "usage: $0 <work folder> <image folder>" >&2; exit 2; }
image="$2"
mkdir -p "$1"
vm="$(cd "$1" && pwd)"
source "$here/macos_vm_lib.sh"
[ ! -e "$image" ] || vm_fail "$image is already there; give a new folder for the image"
VM_LOGIN=admin
port=2222

clean_up() {
  if vm_alive; then vm_quit; fi
}
trap clean_up EXIT

if [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; then bash "$here/clear_disk.sh" --keep-tools; fi
INPUTS_ARCH=arm64 bash "$here/prepare_host.sh"
rm -rf "$image.part"
bash "$here/build_arm64_emulator.sh" "$vm" "$image.part"

mv "$image.part/disk.img" "$image.part/aux.img" "$vm/"
bash "$here/boot_arm64.sh" "$image.part" "$vm" 4 8192 "$port"

deadline="$(clock_at "$MACOS_VM_LOGIN_LIMIT")"
while :; do
  vm_alive || { vm_report; vm_fail "the virtual machine ended before ssh answered"; }
  # A guest that does not answer yet gives no key, which is not yet a fault.
  ssh-keyscan -T 60 -t ed25519 -p "$port" 127.0.0.1 2>/dev/null | awk '$2 == "ssh-ed25519" { print $2 " " $3 }' > "$vm/hostkey" || true
  if [ -s "$vm/hostkey" ]; then break; fi
  if clock_past "$(clock_at)" "$deadline"; then vm_give_up "ssh did not answer within $MACOS_VM_LOGIN_LIMIT seconds"; fi
  sleep "$MACOS_VM_LOGIN_PAUSE"
done
vm_known_host "$vm/hostkey"
vm_wait_login || vm_give_up "the user admin of the fetched system cannot log in"

make_user() {
  vm_ssh_password 'cat > /tmp/user.sh && echo admin | sudo -S sh /tmp/user.sh' < "$here/guest_arm64_user.sh"
}
bounded "$MACOS_VM_LOGIN_LIMIT" make_user || vm_give_up "the user runner could not be made"
VM_LOGIN=runner
bounded "$MACOS_VM_TRY_LIMIT" vm_ssh_password 'sudo -n true' || vm_give_up "the user runner cannot log in or has no sudo"
# The connection ends with the guest, so its status says nothing.
bounded "$MACOS_VM_TRY_LIMIT" vm_ssh_password 'sudo shutdown -h now' || true
vm_wait_end || vm_give_up "the guest did not shut down, so its disk may not be whole"

mv "$vm/disk.img" "$vm/aux.img" "$image.part/"
mv "$vm/hostkey" "$image.part/ssh_host.pub"
chmod a-w "$image.part"/*
mv "$image.part" "$image"
ls -lh "$image"
