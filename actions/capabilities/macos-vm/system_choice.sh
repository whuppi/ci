#!/usr/bin/env bash
# Decides which macOS the arm64 machine boots, from the row's `macos-vm-system`.
#
# The key is the major version of macOS; systems.txt maps it to the image. Empty is the
# first line of that table. A number that is not in the table is refused with the list,
# and so is the key on the x64 machine, whose system is its own image. A caller that
# names the image itself (INPUTS_SYSTEM) gets that one, and no version is held to it.
#
# Input by environment:
#   INPUTS_ARCH             x64 or arm64 (default x64)
#   ROW_MACOS_VM_SYSTEM     the key's value, may be empty
#   INPUTS_SYSTEM           <name>:<tag> of an image, may be empty
#   RESULT_FILE             when set, a file that gets system=<name>:<tag> and
#                           macos=<the major version the guest must answer>
# Override for the offline test: MACOS_VM_SYSTEMS, the table (default systems.txt here).
#
# Usage: system_choice.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
table="${MACOS_VM_SYSTEMS:-$here/systems.txt}"
wanted="${ROW_MACOS_VM_SYSTEM:-}"
system="${INPUTS_SYSTEM:-}"

die() {
  echo "::error::macos-vm: $*" >&2
  exit 1
}

if [ "${INPUTS_ARCH:-x64}" != arm64 ]; then
  [ -z "$wanted" ] || die "macos-vm-system is for the arm64 machine; the x64 machine runs the system of its image, so take the key off this row"
  write_result system ""
  write_result macos ""
  exit 0  # passes: the x64 machine has its system in its image
fi

if [ -n "$system" ]; then
  [ -z "$wanted" ] || die "the machine is given both the image $system and macos-vm-system $wanted; name one"
  macos=""
else
  line="$(awk -F'\t' -v w="$wanted" '/^[ \t]*(#|$)/ { next } w == "" || ($1 "") == (w "") { print $1 "\t" $2; exit }' "$table")"
  if [ -z "$line" ]; then
    list="$(awk -F'\t' '/^[ \t]*(#|$)/ { next } { printf "%s%s", sep, $1; sep = " " }' "$table")"
    die "macos-vm-system is one of: $list; got '$wanted'"
  fi
  IFS=$'\t' read -r macos system <<< "$line"
fi
echo "macos-vm: the system of this row: $system"
write_result system "$system"
write_result macos "$macos"
