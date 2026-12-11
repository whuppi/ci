#!/usr/bin/env bash
# Records what a row's make target ran on, then checks it is what the row asked for.
#
# The check of make-target: `make check-row` runs it as a row's make target, on
# the host or inside the machine of the linux-vm capability. It writes
# test-results/report.txt (kernel, C library, a JDK, a display, the kvm device
# and the Dart SDK that fvm gives, each when the machine has it) and then
# fails unless the report holds what the row's system gives:
#   host, Linux            a JDK, a display, a writable kvm device, a Dart SDK
#   host, macOS or Windows a JDK, a Dart SDK
#   inside linux-vm        a Dart SDK, and the machine of check_linux_vm.sh:
#                          its release, kernel and C library
# The host row asks for java, headless-display and hw-accel (the last two do
# nothing off Linux); the machine row asks for linux-vm alone, since a JDK, a
# display and kvm do not work inside it.
#
# Env: WHERE, host (the default) or the machine's image name, passed by the row
# as the make argument WHERE=<image>. DISPLAY is read as the virtual display's.
# MAKE_TARGET_REPORT, the report file (default test-results/report.txt in the
# current folder); a package's Makefile points it at its own test-results so
# that the results of a run inside the machine come back to the host.
#
# Overrides for the offline test (check_row_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   MAKE_TARGET_UNAME      the program that prints the kernel and the system
#                          (default uname)
#   MAKE_TARGET_LDD        the program that prints the C library (default ldd)
#   MAKE_TARGET_KVM        the kvm device (default /dev/kvm)
#   MAKE_TARGET_JAVA       the program that prints the JDK (default java)
#   MAKE_TARGET_FVM        the fvm program (default fvm)
#   MAKE_TARGET_VM_CHECK   the machine's check (default
#                          actions/capabilities/linux-vm/check_linux_vm.sh)
#
# Usage: [WHERE=<image>] check_row.sh
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

die() {
  echo "::error::make-target: $*" >&2
  exit 1
}

where="${WHERE:-host}"
report="${MAKE_TARGET_REPORT:-test-results/report.txt}"
uname_cmd="${MAKE_TARGET_UNAME:-uname}"
ldd_cmd="${MAKE_TARGET_LDD:-ldd}"
kvm="${MAKE_TARGET_KVM:-/dev/kvm}"
java_cmd="${MAKE_TARGET_JAVA:-java}"
fvm_cmd="${MAKE_TARGET_FVM:-fvm}"
vm_check="${MAKE_TARGET_VM_CHECK:-$here/../capabilities/linux-vm/check_linux_vm.sh}"

system="$("$uname_cmd" -s)"
mkdir -p "$(dirname "$report")"
{
  "$uname_cmd" -r
  if command -v "$ldd_cmd" > /dev/null 2>&1; then "$ldd_cmd" --version 2>&1 | sed -n 1p; fi
  if command -v "$java_cmd" > /dev/null 2>&1; then
    echo "java=present"
    "$java_cmd" -version 2>&1
  fi
  if [ -n "${DISPLAY:-}" ]; then echo "display=set"; fi
  if [ -w "$kvm" ]; then echo "kvm=writable"; fi
} > "$report"
dart_status=0
dart_out="$("$fvm_cmd" dart --version 2>&1)" || dart_status=$?
printf '%s\n' "$dart_out" >> "$report"
echo "WHERE=$where" >> "$report"
cat "$report"

has() { grep -F "$1" "$report" > /dev/null; }

[ "$dart_status" = 0 ] || die "'fvm dart --version' failed with exit $dart_status: $dart_out"
has "Dart SDK version" || die "wanted the Dart SDK version in $report, found: $dart_out"

if [ "$where" = host ]; then
  has "java=present" || die "wanted a JDK (java=present) on the host, found none: the row's java did not take effect"
  case "$system" in
    Linux)
      has "display=set" || die "wanted a display (display=set) on a Linux host, found none: the row's headless-display did not take effect"
      has "kvm=writable" || die "wanted $kvm writable on a Linux host, found it is not: the row's hw-accel did not take effect"
      ;;
  esac
else
  [ "$system" = Linux ] || die "wanted a Linux machine for WHERE=$where, found $system"
  WHERE="$where" bash "$vm_check" || exit 1
fi
echo "make-target: the row ran on $where ($system) with what it asked for"
