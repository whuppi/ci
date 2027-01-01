#!/usr/bin/env bash
# Starts the installed system, logs in for the first time, installs the Command Line
# Tools, and the Xcodes of MACOS_VM_XCODE_DIR when it is set (install_xcode.sh), and
# shuts the system down.
#
# The first start makes the user and posts the guest's host key (guest_first.sh), which
# is waited for before the first login, so that this login too checks the host.
#
# build_image.sh runs it with the web server for the guest already up.
#
# Usage: install_tools.sh <work folder>
: "${MACOS_VM_FIRST_LIMIT:=1200}"   # seconds the first start may take to make the user
: "${MACOS_VM_TOOLS_LIMIT:=5400}"   # seconds the Command Line Tools may take
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
vm="$(cd "${1:?usage: install_tools.sh <work folder>}" && pwd)"
source "$here/macos_vm_lib.sh"

rm -f "$vm/posts/hostkey"
vm_args 4 12288 2222 "$vm/OVMF_CODE.fd" "$vm/OVMF_VARS.fd" "$vm/OpenCore.qcow2"
vm_start -drive "id=hd,if=none,format=qcow2,cache=unsafe,discard=unmap,file=$vm/disk.qcow2" \
  -device "ide-hd,bus=sata.4,drive=hd,rotation_rate=1"

deadline="$(clock_at "$MACOS_VM_FIRST_LIMIT")"
while [ ! -s "$vm/posts/hostkey" ]; do
  vm_alive || { vm_report; vm_fail "the virtual machine ended at its first start"; }
  if clock_past "$(clock_at)" "$deadline"; then vm_give_up "the first start did not make the user within $MACOS_VM_FIRST_LIMIT seconds"; fi
  sleep 15
  vm_shot first || true
done
vm_known_host "$vm/posts/hostkey"
vm_wait_login || vm_give_up "the user of the image cannot log in"

tools() {
  vm_ssh_password 'bash -s' < "$here/guest_tools.sh"
}
bounded "$MACOS_VM_TOOLS_LIMIT" tools || vm_give_up "the Command Line Tools were not installed"
bash "$here/install_xcode.sh" "$vm"

# The connection ends with the guest, so its status says nothing.
bounded "$MACOS_VM_TRY_LIMIT" vm_ssh_password 'sudo shutdown -h now' || true
vm_wait_end || vm_give_up "the guest did not shut down, so its disk may not be whole"
echo "macos-vm: the image is ready"
