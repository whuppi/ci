#!/usr/bin/env bash
# Prepares the user of the installed system: starts the recovery system once more and
# lets it write, onto the installed disk, a job that makes the user at the next start.
#
# The installed disk is plugged in only when the recovery system runs, so the boot menu
# has nothing else to start. The recovery system runs guest_user.sh and shuts down.
#
# build_image.sh runs it with the web server for the guest already up.
#
# Usage: add_user.sh <work folder>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
vm="$(cd "${1:?usage: add_user.sh <work folder>}" && pwd)"
source "$here/macos_vm_lib.sh"

rm -f "$vm/posts/written"
vm_args 4 12288 2222 "$vm/OVMF_CODE.fd" "$vm/OVMF_VARS.fd" "$vm/OpenCore.qcow2"
vm_start -drive "id=im,if=none,format=raw,file=$vm/BaseSystem.img" -device "ide-hd,bus=sata.3,drive=im" \
  -drive "id=hd,if=none,format=qcow2,cache=unsafe,discard=unmap,file=$vm/disk.qcow2"
vm_recovery user-terminal
vm_say "device_add usb-storage,bus=xhci.0,drive=hd,id=late"
sleep 25
vm_type "curl -s http://10.0.2.2:8000/user.sh | sh"

ended=0
vm_wait_end || ended=1
if ! grep -F "done" "$vm/posts/written" > /dev/null 2>&1; then
  cat "$vm/posts/written" >&2 2>/dev/null || true
  vm_give_up "the recovery system did not write the user's setup onto the disk"
fi
# The files are synced before the guest posts, so a recovery system that does not power
# off is ended here.
[ "$ended" -eq 0 ] || vm_quit
echo "macos-vm: the user is prepared"
