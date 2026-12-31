#!/usr/bin/env bash
# Makes a Linux host ready to run the macOS virtual machine: KVM open to the job's
# user, the processor registers macOS asks for ignored, and qemu installed.
#
# KVM comes first, so that a machine without it is refused before anything is
# downloaded. Hosted Linux runners have the device, closed to the job's user; the udev
# rule is the one capabilities/hw-accel writes.
#
# The arm64 machine is emulated and needs no KVM: for it only the tools are installed;
# the emulator's own packages are named in its image.
#
# Input by environment: INPUTS_ARCH, x64 or arm64 (default x64).
#
# Override for the offline test: MACOS_VM_KVM, the kvm device (default /dev/kvm).
#
# Usage: prepare_host.sh [<more packages>...]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
if [ "${INPUTS_ARCH:-x64}" = arm64 ]; then
  bash "$here/../../../tool/ci/apt_install.sh" socat imagemagick sshpass zstd "$@"
  exit 0  # passes: the emulated machine needs nothing more of the host
fi
kvm="${MACOS_VM_KVM:-/dev/kvm}"

if [ -e "$kvm" ] && [ ! -w "$kvm" ]; then
  echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules > /dev/null
  sudo udevadm control --reload-rules
  sudo udevadm trigger --name-match=kvm
  sudo udevadm settle
fi
if [ ! -w "$kvm" ]; then
  echo "::error::macos-vm: $kvm is missing or not writable (a closed device was tried with the udev rule first): this machine gives no KVM, and macOS is far too slow without it" >&2
  exit 1
fi
echo 1 | sudo tee /sys/module/kvm/parameters/ignore_msrs > /dev/null

bash "$here/../../../tool/ci/apt_install.sh" qemu-system-x86 qemu-utils socat imagemagick sshpass zstd "$@"
