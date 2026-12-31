#!/usr/bin/env bash
# Prints one line with the machine's processors, memory and load.
#
# Hosted machines of one label differ in speed, and a neighbour's load slows them, so a
# row that took longer than usual is judged with this line of its log. A part that
# cannot be read is a question mark: this step never fails a row.
#
# Override for the offline test (machine_test.sh):
#   MACHINE_PROC   the folder of the kernel's files on Linux and in Windows' Git Bash
#                  (default /proc)
#
# Usage: machine.sh
set -uo pipefail

proc="${MACHINE_PROC:-/proc}"
if [ "$(uname -s)" = Darwin ]; then
  count="$(sysctl -n hw.ncpu 2>/dev/null)"
  model="$(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
  memory="$(sysctl -n hw.memsize 2>/dev/null)"
  load="$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{ print $1, $2, $3 }')"
else
  count="$(grep -c '^processor' "$proc/cpuinfo" 2>/dev/null)"
  model="$(sed -n 's/^model name[[:space:]]*: *//p' "$proc/cpuinfo" 2>/dev/null | sed -n 1p)"
  memory="$(awk '/^MemTotal:/ { print $2 * 1024 }' "$proc/meminfo" 2>/dev/null)"
  load="$(awk '{ print $1, $2, $3 }' "$proc/loadavg" 2>/dev/null)"
fi
if [ -n "$memory" ]; then memory="$(awk -v b="$memory" 'BEGIN { printf "%.1f", b / 1073741824 }')"; fi
echo "row: this machine has ${count:-?} processors (${model:-?}), ${memory:-?} GB of memory and a load of ${load:-?}"
exit 0  # passes: a line for the log, whatever could be read
