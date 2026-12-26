#!/usr/bin/env bash
# Checks that a machine gives an emulator the hardware acceleration it asks for.
#
# The check of the hw-accel capability: `make check-hw-accel` runs it, on a
# runner after the capability set the machine up, or on a developer's machine.
# On Linux it fails unless the kvm device exists and the user can read and write
# it, which is what the capability's udev rule gives. macOS has
# Hypervisor.framework and Windows has WHPX built in, the capability does
# nothing there, so the check passes with a note.
#
# Overrides for the offline test (check_hw_accel_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   HW_ACCEL_UNAME   the system name to judge (default: the output of uname -s)
#   HW_ACCEL_KVM     the kvm device to ask (default /dev/kvm)
#
# Usage: check_hw_accel.sh
set -euo pipefail

die() {
  echo "::error::hw-accel: $*" >&2
  exit 1
}

system="${HW_ACCEL_UNAME:-$(uname -s)}"
case "$system" in
  Linux) ;;
  Darwin)
    echo "hw-accel: macOS has Hypervisor.framework built in; nothing to check"
    exit 0  # passes: macOS has the hypervisor built in
    ;;
  MINGW* | MSYS* | CYGWIN*)
    echo "hw-accel: Windows has WHPX built in; nothing to check"
    exit 0  # passes: Windows has WHPX built in
    ;;
  *) die "this system is not known: $system" ;;
esac

kvm="${HW_ACCEL_KVM:-/dev/kvm}"
[ -e "$kvm" ] || die "wanted $kvm, found none: this machine does not offer KVM"
[ -r "$kvm" ] || die "wanted $kvm readable, found it is not: the capability's udev rule did not take effect"
[ -w "$kvm" ] || die "wanted $kvm writable, found it is not: the capability's udev rule did not take effect"
echo "hw-accel: $kvm is readable and writable"
