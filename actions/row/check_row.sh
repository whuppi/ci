#!/usr/bin/env bash
# Records what a row's make target ran on, then checks it is what the row asked for.
#
# The check of row: `make check-row` runs it as a row's make target, on
# the host or inside the machine of the linux-vm capability. It writes
# test-results/report.txt (kernel, C library, a JDK, a display, the kvm device
# and the Dart SDK that fvm gives, each when the machine has it) and then
# fails unless the report holds what the row asked for:
#   every row        a Dart SDK
#   on the host      a JDK (the row's java)
#   on Linux         a display (the row's headless-display), on the host and
#                    inside the machine alike
#   inside linux-vm  the machine of check_linux_vm.sh: its release, kernel and
#                    C library
#   in a virtual Mac macOS, at the version the table of places names for it
#                    (WHERE=mac-26); no JDK and no display are asked for
# A row on macOS or Windows asks for no display: a virtual display exists on
# Linux only. The kvm device is recorded and not asked for: hw-accel has its
# own check.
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
#   MAKE_TARGET_PLACES     the table of places (default
#                          tool/support_matrix/data/places.json)
#   MAKE_TARGET_SW_VERS    the program that prints macOS's version (default sw_vers)
#
# Usage: [WHERE=<image>] check_row.sh
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

die() {
  echo "::error::row: $*" >&2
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
places="${MAKE_TARGET_PLACES:-$here/../../tool/support_matrix/data/places.json}"
sw_vers_cmd="${MAKE_TARGET_SW_VERS:-sw_vers}"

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

if [ "$system" = Linux ]; then
  has "display=set" || die "wanted a display (display=set) on Linux, found none: the row's headless-display did not take effect"
fi
# A WHERE that names a virtual Mac of the table of places is its macOS machine.
machine_version=""
if [ "$where" != host ] && [ -f "$places" ]; then
  machine_version="$(jq -r --arg m "$where" '.machines[$m].version // ""' "$places")"
fi
if [ -n "$machine_version" ]; then
  [ "$system" = Darwin ] || die "wanted macOS for WHERE=$where, found $system"
  found="$("$sw_vers_cmd" -productVersion)"
  [ "$found" = "$machine_version" ] || die "wanted macOS $machine_version for WHERE=$where, which the table of places names, found $found"
elif [ "$where" = host ]; then
  has "java=present" || die "wanted a JDK (java=present) on the host, found none: the row's java did not take effect"
else
  [ "$system" = Linux ] || die "wanted a Linux machine for WHERE=$where, found $system"
  WHERE="$where" bash "$vm_check" || exit 1
fi
echo "row: the row ran on $where ($system) with what it asked for"
