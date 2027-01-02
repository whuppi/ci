#!/usr/bin/env bash
# Starts the arm64 macOS machine: qemu's vmapple machine with no graphics, whose arm64
# code Rootstock translates to x64 inside a KVM machine. It starts qemu and returns; the
# caller waits for ssh.
#
# Rootstock is asked first whether it can run on this processor; its own sentence is the
# error when it cannot. It keeps the code it translated in a file, so that code used twice
# is translated once. It takes up to 5 GB of memory beside the guest's.
#
# The guest stands still while the host reads its memory back from a swap on a disk. So
# where 9 GiB stay beside the guest's memory, qemu runs without the swap, as Rootstock's
# docs/qemu.md asks. With less the swap stays allowed: Linux would end the machine for want
# of memory, which is worse than a slow one.
#
# The arguments of qemu follow boot-ambrosia.sh of
# github.com/steelbrain/experiment-macOS-arm64-on-linux-x86, without its graphics card.
# The emulator, Rootstock and the firmware come from the image folder. The machine's
# number and its aux.img are made from the pulled system's config.json and nvram.bin;
# aux.img and disk.img, which the caller put there, are the state folder's own and are
# written to.
# An emulator that ends right away fails here, with the end of its log.
#
# Input by environment:
#   MACOS_VM_ARM64_BUNDLE   `true` loads Config.cpio, the kernel additions of that project;
#                           without it the guest starts as Apple made it (default false)
#   MACOS_VM_GRAPHICS       `true` adds the graphics device that screen_lib.sh describes, and
#                           with it those kernel additions (default false)
#   MACOS_VM_AGENT_OFF      `true` leaves the guest agent's port out; screen_arm64.sh sets it
#                           for the second start when the guest says the agent is off
#   MACOS_VM_TRANSLATED     the file of the translated code (default translated-code in the
#                           state folder's qemu folder), or a file in a folder of its own,
#                           which is opened to the machine's user. It grows to 15 GB at
#                           most; a row used 1 to 2
# Overrides for the offline test: MACOS_VM_MEMINFO, the host's numbers, and MACOS_VM_CGROUP,
# the control group of a machine without swap.
#
# Usage: boot_arm64.sh <image folder> <system folder> <state folder> <cpus> <memory in MB> <ssh port>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 6 ] || { echo "usage: $0 <image folder> <system folder> <state folder> <cpus> <memory in MB> <ssh port>" >&2; exit 2; }
image="$(cd "$1" && pwd)"
system="$(cd "$2" && pwd)"
vm="$(cd "$3" && pwd)"
cpus="$4"
memory="$5"
port="$6"
source "$here/macos_vm_lib.sh"

packages=()
while IFS= read -r name; do packages+=("$name"); done < "$image/packages.txt"
bash "$here/../../../tool/ci/apt_install.sh" "${packages[@]}"

# 0: it can. 2: this processor could not be tested, which is no refusal.
code=0
answer="$(bounded_out "$MACOS_VM_TRY_LIMIT" "$image/qemu-system-aarch64" -machine none -nodefaults -display none \
  -accel "rootstock,monitor=$image/rootstock.bin,check=on" 2>&1)" || code=$?
echo "macos-vm: ${answer:-Rootstock gave no answer}"
if [ "$code" -ne 0 ] && [ "$code" -ne 2 ]; then
  vm_fail "Rootstock cannot run an arm64 machine here (exit $code): ${answer:-no answer}"
fi

# The machine reads nvram.bin without its first 16 KiB, as boot-ambrosia.sh trims it.
dd if="$system/nvram.bin" of="$vm/aux.img" bs=16384 skip=1 status=none
ecid="$(python3 - "$system/config.json" <<'PYTHON'
import base64
import json
import plistlib
import sys

with open(sys.argv[1], encoding="utf8") as config:
    print(plistlib.loads(base64.b64decode(json.load(config)["ecid"]))["ECID"])
PYTHON
)"
export VM_QEMU="$image/qemu-system-aarch64"
# The translated code. qemu makes the file, as the machine's user, so that user writes its
# folder: $vm/qemu, which it writes anyway, or a folder of the file's own, never one that
# holds anything else.
store="${MACOS_VM_TRANSLATED:-$vm/qemu/translated-code}"
folder="$(dirname "$store")"
mkdir -p "$folder"
if [ "$folder" != "$vm/qemu" ]; then
  other="$(find "$folder" -mindepth 1 -maxdepth 1 ! -name "$(basename "$store")" | sed -n 1p)"
  [ -z "$other" ] || vm_fail "the folder of the translated code, $folder, is opened to the machine's user, so it holds that file alone, and it holds $other too"
  export VM_WRITE_DIRS="$folder"
fi
# The drives are the x64 machine's (boot_macos_vm.sh). cache=unsafe answers a flush or a
# barrier of the guest without writing the image to the runner's disk; macOS syncs often, and
# each of those writes made it wait. A restart of the guest, or a new qemu on the same disk,
# still reads what was written, from the runner's memory. Given up: what was synced does not
# survive a crash or a power cut of the runner, which ends the job anyway. discard=unmap
# hands back to the runner the room a file deleted in the guest frees, where the guest says so.
fast_disk="cache=unsafe,discard=unmap"
# Cirrus' images start tart-guest-agent as root at every boot. On macOS it looks for a
# console port named tart-version-<2 or more>, the port Tart gives its guests, and with none
# it sends launchd a SIGTERM, which shuts the system down. So a machine has that port
# until the guest says the agent is off (MACOS_VM_AGENT_OFF), which guest_quiet.sh does at
# the first boot. Without the port macOS 27 spends no time on it: its virtio PCI driver
# reads the port's capability list, whose links go down in address, for ever, which costs
# one processor and some 30,000 exits to qemu a second.
VM_ARGS=(
  -accel "rootstock,monitor=$image/rootstock.bin,store=$store,store-size=15G"
  -M "vmapple,uuid=$ecid,memory-backend=ram,dump-guest-core=off"
  -m "${memory}M" -object "memory-backend-memfd,id=ram,size=${memory}M,share=on,prealloc=on"
  -smp "$cpus" -bios "$image/ambrosia.bin"
  -drive "file=$vm/aux.img,if=pflash,format=raw,$fast_disk"
  -drive "file=$vm/disk.img,if=pflash,format=raw,$fast_disk"
  -drive "file=$vm/aux.img,if=none,id=aux,format=raw,$fast_disk"
  -drive "file=$vm/disk.img,if=none,id=root,format=raw,$fast_disk"
  -device "vmapple-virtio-blk-pci,variant=aux,drive=aux"
  -device "vmapple-virtio-blk-pci,variant=root,drive=root"
  -netdev "user,id=net0,ipv6=off,hostfwd=tcp:127.0.0.1:$port-:22"
  -device "virtio-net-pci,netdev=net0,romfile="
  -display none -serial "file:$vm/serial.log" -monitor "unix:$vm/qemu/monitor,server,nowait"
)
if [ "${MACOS_VM_AGENT_OFF:-false}" != true ]; then
  VM_ARGS+=(-device "virtio-serial-pci,id=tart" -chardev "null,id=tartversion"
    -device "virtconsole,bus=tart.0,chardev=tartversion,name=tart-version-2.28.0")
fi
if [ "${MACOS_VM_GRAPHICS:-false}" = true ]; then
  source "$here/screen_lib.sh"
  screen_device "$image"
fi
if [ "${MACOS_VM_ARM64_BUNDLE:-false}" = true ]; then
  VM_ARGS+=(-device "loader,file=$image/Config.cpio,addr=0x120000000,force-raw=on")
fi
printf '%s\n' "$port" > "$vm/port"
total="$(awk '/^MemTotal:/ { printf "%d", $2 / 1024 }' "${MACOS_VM_MEMINFO:-/proc/meminfo}" 2>/dev/null || true)"
beside=$((${total:-0} - memory))
if [ "$beside" -ge 9216 ]; then
  if vm_no_swap; then echo "macos-vm: $beside MiB stay beside the guest, so it runs without the host's swap"
  else echo "::warning::macos-vm: the host gave no control group, so the guest's memory may go to its swap" >&2; fi
fi
mkdir -p "$vm/qemu"
vm_start
vm_watch_memory
