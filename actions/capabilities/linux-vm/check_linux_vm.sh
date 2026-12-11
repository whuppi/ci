#!/usr/bin/env bash
# Checks that the machine it runs on is the Linux the linux-vm capability boots.
#
# The check of the linux-vm capability: `make check-linux-vm` runs it inside the
# machine, as a row's make target does when the row says linux-vm, and the same
# script serves actions/make-target/check_row.sh. It asks the machine for the
# release of its operating system, its kernel and its C library, and fails
# unless each is the image's: Ubuntu 20.04 has VERSION_ID 20.04, a 5.4 kernel
# and glibc 2.31, which no hosted runner is old enough to give.
#
# Env: WHERE, the image's name (default ubuntu-20.04, the capability's default
# and its one known name); the value host means the machine is the runner itself
# and fails the check.
#
# Overrides for the offline test (check_linux_vm_test.sh); each default is what a
# machine uses, so nothing changes when they are unset:
#   LINUX_VM_OS_RELEASE   the file that names the release (default /etc/os-release)
#   LINUX_VM_UNAME        the program that prints the kernel (default uname)
#   LINUX_VM_LDD          the program that prints the C library (default ldd)
#
# Usage: WHERE=ubuntu-20.04 check_linux_vm.sh
set -euo pipefail

die() {
  echo "::error::linux-vm: $*" >&2
  exit 1
}

image="${WHERE:-ubuntu-20.04}"
case "$image" in
  ubuntu-20.04)
    version_id="20.04"
    kernel_start="5.4."
    libc="2.31"
    ;;
  host) die "wanted a machine of the capability, found the runner itself: WHERE says host" ;;
  *) die "the image $image is not known; the known image is ubuntu-20.04" ;;
esac

os_release="${LINUX_VM_OS_RELEASE:-/etc/os-release}"
[ -f "$os_release" ] || die "wanted $os_release, found none"
grep -F "VERSION_ID=\"$version_id\"" "$os_release" > /dev/null \
  || die "wanted VERSION_ID \"$version_id\" for $image, found: $(grep -F VERSION_ID= "$os_release" || echo none)"
echo "VERSION_ID=\"$version_id\""

kernel="$("${LINUX_VM_UNAME:-uname}" -r)" || die "'uname -r' failed"
echo "$kernel"
case "$kernel" in
  "$kernel_start"*) ;;
  *) die "wanted a kernel $kernel_start* for $image, found $kernel" ;;
esac

ldd_out="$("${LINUX_VM_LDD:-ldd}" --version 2>&1)" || die "'ldd --version' failed"
ldd_line="$(sed -n 1p <<< "$ldd_out")"
echo "$ldd_line"
case "$ldd_line" in
  *"$libc"*) ;;
  *) die "wanted the C library $libc for $image, found $ldd_line" ;;
esac
