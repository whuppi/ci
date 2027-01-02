#!/usr/bin/env bash
# Makes a Linux host ready to run the macOS virtual machine: KVM open to the job's
# user, the processor registers macOS asks for ignored, and qemu installed.
#
# KVM comes first, so that a machine without it is refused before anything is
# downloaded. Hosted Linux runners have the device, closed to the job's user; the udev
# rule is the one capabilities/hw-accel writes.
#
# The arm64 machine needs KVM too, and a processor with AVX2, since Rootstock translates to
# it: a machine without either is refused here, before its system of 77 GB is pulled. For
# it only the tools are installed; the emulator's own packages are named in its image.
#
# Input by environment: INPUTS_ARCH, x64 or arm64 (default x64).
#
# Overrides for the offline test: MACOS_VM_KVM, the kvm device (default /dev/kvm), and
# MACOS_VM_CPUINFO, the list of the processor's abilities (default /proc/cpuinfo).
#
# Usage: prepare_host.sh [<more packages>...]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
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
if [ "${INPUTS_ARCH:-x64}" = arm64 ]; then
  if ! grep -qw avx2 "${MACOS_VM_CPUINFO:-/proc/cpuinfo}"; then
    echo "::error::macos-vm: this machine's processor has no AVX2, which the arm64 machine needs" >&2
    exit 1
  fi
  bash "$here/../../../tool/ci/apt_install.sh" acl socat imagemagick sshpass zstd "$@"
  exit 0  # passes: the arm64 machine brings its own qemu and needs no switch of KVM
fi
echo 1 | sudo tee /sys/module/kvm/parameters/ignore_msrs > /dev/null

bash "$here/../../../tool/ci/apt_install.sh" qemu-system-x86 qemu-utils acl socat imagemagick sshpass zstd "$@"
