#!/usr/bin/env bash
# Starts the arm64 macOS machine: an Apple chip emulated in software, qemu's vmapple
# machine with no graphics. It starts qemu and returns; the caller waits for ssh.
#
# The arguments of qemu follow boot-ambrosia.sh of
# github.com/steelbrain/experiment-macOS-arm64-on-linux-x86, without its graphics card.
# The emulator, its firmware (ambrosia.bin) and the machine's number (ecid) come from
# the image folder; disk.img and aux.img are the state folder's own and are written to.
# An emulator that ends right away fails here, with the end of its log.
#
# Input by environment: MACOS_VM_ARM64_BUNDLE, `true` loads Config.cpio, the kernel
# additions of that project; without it the guest starts as Apple made it (default false).
#
# Usage: boot_arm64.sh <image folder> <state folder> <cpus> <memory in MB> <ssh port>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 5 ] || { echo "usage: $0 <image folder> <state folder> <cpus> <memory in MB> <ssh port>" >&2; exit 2; }
image="$(cd "$1" && pwd)"
vm="$(cd "$2" && pwd)"
cpus="$3"
memory="$4"
port="$5"
source "$here/macos_vm_lib.sh"

packages=()
while IFS= read -r name; do packages+=("$name"); done < "$image/packages.txt"
bash "$here/../../../tool/ci/apt_install.sh" "${packages[@]}"

VM_QEMU="$image/qemu-system-aarch64"
VM_ARGS=(
  -accel "tcg,thread=multi"
  -M "vmapple,uuid=$(cat "$image/ecid"),memory-backend=ram,dump-guest-core=off"
  -m "${memory}M" -object "memory-backend-memfd,id=ram,size=${memory}M,share=on"
  -smp "$cpus" -bios "$image/ambrosia.bin"
  -drive "file=$vm/aux.img,if=pflash,format=raw"
  -drive "file=$vm/disk.img,if=pflash,format=raw"
  -drive "file=$vm/aux.img,if=none,id=aux,format=raw"
  -drive "file=$vm/disk.img,if=none,id=root,format=raw"
  -device "vmapple-virtio-blk-pci,variant=aux,drive=aux"
  -device "vmapple-virtio-blk-pci,variant=root,drive=root"
  -netdev "user,id=net0,ipv6=off,hostfwd=tcp:127.0.0.1:$port-:22"
  -device "virtio-net-pci,netdev=net0,romfile="
  -display none -serial "file:$vm/serial.log" -monitor "unix:$vm/monitor,server,nowait"
)
if [ "${MACOS_VM_ARM64_BUNDLE:-false}" = true ]; then
  VM_ARGS+=(-device "loader,file=$image/Config.cpio,addr=0x120000000,force-raw=on")
fi
printf '%s\n' "$port" > "$vm/port"
vm_start
