#!/usr/bin/env bash
# Writes down how little memory the host had left, and how much of its swap was used, while
# a virtual machine ran. vm_watch_memory starts it beside each start of a machine, and it
# ends with that start. A machine that is started a second time in the same folder goes on
# with the numbers of the first.
#
# A machine whose memory the host writes to its swap stands still until it is read back, and
# a look at the end of a row misses the moment. The file `memory` of the state folder always
# holds the two numbers so far, in MiB: the least memory that was free, and the most swap
# that was used. stop_macos_vm.sh prints them.
#
# Override for the offline test: MACOS_VM_MEMINFO, the host's numbers (default
# /proc/meminfo). A host without that file is no Linux, and nothing is written.
#
# Usage: watch_memory.sh <state folder>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
vm="$(cd "${1:?usage: watch_memory.sh <state folder>}" && pwd)"
source "$here/macos_vm_lib.sh"

pid="$(cat "$vm/pid")"
least=""
most=0
if [ -s "$vm/memory" ]; then read -r least most < "$vm/memory"; fi
while kill -0 "$pid" 2>/dev/null; do
  read -r free swap <<< "$(vm_host_memory)"
  [ -n "$free" ] || exit 0  # passes: this host has no such numbers to write down
  if [ -z "$least" ] || [ "$free" -lt "$least" ]; then least="$free"; fi
  if [ "$swap" -gt "$most" ]; then most="$swap"; fi
  printf '%s %s\n' "$least" "$most" > "$vm/memory.part"
  mv "$vm/memory.part" "$vm/memory"
  sleep "$MACOS_VM_MEMORY_PAUSE"
done
