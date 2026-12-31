#!/usr/bin/env bash
# Installs macOS on the empty disk: starts the recovery system, types one command into
# its terminal, and waits for the setup screen of the installed system.
#
# The installer says nothing for 10 to 15 minutes before its restart, so silence is
# never read as a fault: only the end of the machine and the whole limit are. The setup
# screen is known by the size of its picture: after 20 minutes, four pictures in a row,
# a minute apart, of 22,000 to 40,000 bytes. The desktop's pictures and the black
# screens of the restarts are outside that range.
#
# build_image.sh runs it with the web server for the guest already up.
#
# Usage: install_macos.sh <work folder>
: "${MACOS_VM_INSTALL_LIMIT:=6000}"   # seconds the whole installation may take
: "${MACOS_VM_SETTLE_PAUSE:=1200}"    # seconds before a picture can be the setup screen
: "${MACOS_VM_PICTURE_PAUSE:=60}"     # seconds between two pictures
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
vm="$(cd "${1:?usage: install_macos.sh <work folder>}" && pwd)"
source "$here/macos_vm_lib.sh"

vm_args 4 12288 2222 "$vm/OVMF_CODE.fd" "$vm/OVMF_VARS.fd" "$vm/OpenCore.qcow2"
vm_start -drive "id=im,if=none,format=raw,file=$vm/BaseSystem.img" -device "ide-hd,bus=sata.3,drive=im" \
  -drive "id=hd,if=none,format=qcow2,cache=unsafe,discard=unmap,file=$vm/disk.qcow2" \
  -device "ide-hd,bus=sata.4,drive=hd,rotation_rate=1"
vm_recovery install-terminal
vm_type "curl -s http://10.0.2.2:8000/install.sh | sh"

began="$(clock_at)"
deadline="$(clock_at "$MACOS_VM_INSTALL_LIMIT")"
settled="$(clock_at "$MACOS_VM_SETTLE_PAUSE")"
same=0
minute=0
while [ "$same" -lt 4 ]; do
  if clock_past "$(clock_at)" "$deadline"; then
    vm_give_up "the setup screen did not come within $MACOS_VM_INSTALL_LIMIT seconds"
  fi
  sleep "$MACOS_VM_PICTURE_PAUSE"
  minute=$((minute + 1))
  vm_alive || { vm_report; vm_fail "the virtual machine ended while macOS was installed"; }
  size=0
  if vm_shot "$(printf 'install-%03d' "$minute")"; then size="$(wc -c < "$vm/shots/last.png" | tr -d ' ')"; fi
  if clock_past "$(clock_at)" "$settled" && [ "$size" -gt 22000 ] && [ "$size" -lt 40000 ]; then
    same=$((same + 1))
  else
    same=0
  fi
done
echo "macos-vm: macOS is installed, after $(awk -v b="$began" -v n="$(clock_at)" 'BEGIN { printf "%d", (n - b) / 60 }') minutes"
# The setup screen takes no shutdown; the installed system has written its files by now.
vm_say system_powerdown
sleep 20
vm_quit
