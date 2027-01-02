#!/usr/bin/env bash
# Prints one line with the machine's processors, their maker and x86-64 level, memory
# and load.
#
# Hosted machines of one label differ in speed, and a neighbour's load slows them, so a
# row that took longer than usual is judged with this line of its log. A part that
# cannot be read is a question mark, and a maker or level the system does not report is
# left out: this step never fails a row. The maker is the kernel's vendor word and the
# level is what its flags add up to (the x86-64 psABI's levels, whose third and fourth
# are in the table of places), never read off the processor's name: a hypervisor can hide
# an instruction set that the name has.
#
# Override for the offline test (machine_test.sh):
#   MACHINE_PROC   the folder of the kernel's files on Linux and in Windows' Git Bash
#                  (default /proc)
#   PLACES_FILE    the table of places (default tool/support_matrix/data/places.json)
#
# Usage: machine.sh
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
proc="${MACHINE_PROC:-/proc}"
vendor=""
flags=""
if [ "$(uname -s)" = Darwin ]; then
  count="$(sysctl -n hw.ncpu 2>/dev/null)"
  model="$(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
  vendor="$(sysctl -n machdep.cpu.vendor 2>/dev/null)"  # an Intel Mac has it, an arm64 one not
  memory="$(sysctl -n hw.memsize 2>/dev/null)"
  load="$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{ print $1, $2, $3 }')"
else
  count="$(grep -c '^processor' "$proc/cpuinfo" 2>/dev/null)"
  model="$(sed -n 's/^model name[[:space:]]*: *//p' "$proc/cpuinfo" 2>/dev/null | sed -n 1p)"
  vendor="$(sed -n 's/^vendor_id[[:space:]]*: *//p' "$proc/cpuinfo" 2>/dev/null | sed -n 1p)"
  flags="$(sed -n 's/^flags[[:space:]]*: *//p' "$proc/cpuinfo" 2>/dev/null | sed -n 1p)"
  memory="$(awk '/^MemTotal:/ { print $2 * 1024 }' "$proc/meminfo" 2>/dev/null)"
  load="$(awk '{ print $1, $2, $3 }' "$proc/loadavg" 2>/dev/null)"
fi
if [ -n "$memory" ]; then memory="$(awk -v b="$memory" 'BEGIN { printf "%.1f", b / 1073741824 }')"; fi

# has <flag...>: the kernel names every one of them
has() {
  local flag
  for flag in "$@"; do
    case " $flags " in *" $flag "*) ;; *) return 1 ;; esac
  done
}
level=""
places="${PLACES_FILE:-$here/../../tool/support_matrix/data/places.json}"
# words <level>: the flags the table says a level adds.
words() { jq -r --arg l "$1" '.levels[$l] // [] | join(" ")' "$places" 2>/dev/null; }
if has lm cmov cx8 fpu fxsr mmx syscall sse2; then
  level="x86-64"
  if has cx16 lahf_lm popcnt pni sse4_1 sse4_2 ssse3; then
    level="x86-64-v2"
    read -r -a v3 <<< "$(words x86-64-v3)"
    read -r -a v4 <<< "$(words x86-64-v4)"
    if [ "${#v3[@]}" -gt 0 ] && has "${v3[@]}"; then
      level="x86-64-v3"
      if [ "${#v4[@]}" -gt 0 ] && has "${v4[@]}"; then level="x86-64-v4"; fi
    fi
  fi
fi
case "$vendor" in
  GenuineIntel) maker="maker intel" ;;
  AuthenticAMD) maker="maker amd" ;;
  "") maker="" ;;
  *) maker="maker $vendor" ;;
esac
kind="$maker${maker:+${level:+, }}$level"

echo "row: this machine has ${count:-?} processors (${model:-?}${kind:+; $kind}), ${memory:-?} GB of memory and a load of ${load:-?}"
exit 0  # passes: a line for the log, whatever could be read
