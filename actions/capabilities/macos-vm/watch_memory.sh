#!/usr/bin/env bash
# Writes down how little memory the host had left, and how much of its swap was used, while
# a virtual machine ran. vm_watch_memory starts it beside each start of a machine, and it
# ends with that start. A machine that is started a second time in the same folder goes on
# with the numbers of the first.
#
# It writes into the state folder, so whoever empties or deletes that folder ends it first,
# with --end, which returns when the watch is gone. The folder's file `watcher` names it.
#
# A machine whose memory the host writes to its swap stands still until it is read back, and
# a look at the end of a row misses the moment. The file `memory` of the state folder always
# holds the two numbers so far, in MiB: the least memory that was free, and the most swap
# that was used. stop_macos_vm.sh prints them.
#
# Override for the offline test: MACOS_VM_MEMINFO, the host's numbers (default
# /proc/meminfo). A host without that file is no Linux, and nothing is written.
#
# Usage: watch_memory.sh --start <state folder>   starts the watch in the background
#        watch_memory.sh --end <state folder>     ends it and waits until it is gone
#        watch_memory.sh <state folder>           the watch itself
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
mode="watch"
case "${1:-}" in
  --start | --end) mode="${1#--}"; shift ;;
esac
folder="${1:?usage: watch_memory.sh [--start | --end] <state folder>}"
named="$folder/watcher"

if [ "$mode" = end ]; then
  [ -s "$named" ] || exit 0  # passes: no watch was started in this folder
  watcher="$(cat "$named")"
  # The number of a watch that ended by itself can be another program's by now.
  case "$(ps -o args= -p "$watcher" 2>/dev/null)" in
    *watch_memory.sh*)
      kill "$watcher" 2>/dev/null || true
      for _ in $(seq 1 100); do
        kill -0 "$watcher" 2>/dev/null || break
        sleep 0.1
      done
      kill -9 "$watcher" 2>/dev/null || true ;;
  esac
  rm -f "$named"
  exit 0  # passes: nothing writes the numbers any more
fi

if [ "$mode" = start ]; then
  # A machine started again has one watch, not the one of its first start beside it.
  bash "$here/watch_memory.sh" --end "$folder"
  nohup bash "$here/watch_memory.sh" "$folder" > /dev/null 2>&1 < /dev/null &
  started=$!
  # Returns once the watch has named itself, so that an --end right after this finds it.
  for _ in $(seq 1 100); do
    if [ -s "$named" ] || ! kill -0 "$started" 2>/dev/null; then break; fi
    sleep 0.1
  done
  exit 0  # passes: the watch runs, or this host has nothing to watch
fi

vm="$(cd "$folder" && pwd)"
# An end is taken between two writes, and at once in a pause.
nap=""
trap 'kill "$nap" 2>/dev/null || true; exit 0' TERM  # passes: an end was asked for
printf '%s\n' "$$" > "$vm/watcher"
source "$here/macos_vm_lib.sh"

pid="$(cat "$vm/pid")"
least=""
most=0
if [ -s "$vm/memory" ]; then read -r least most < "$vm/memory"; fi
# ps, not kill: qemu may run as another user, whom this one cannot signal.
while ps -p "$pid" > /dev/null 2>&1; do
  read -r free swap <<< "$(vm_host_memory)"
  [ -n "$free" ] || exit 0  # passes: this host has no such numbers to write down
  if [ -z "$least" ] || [ "$free" -lt "$least" ]; then least="$free"; fi
  if [ "$swap" -gt "$most" ]; then most="$swap"; fi
  printf '%s %s\n' "$least" "$most" > "$vm/memory.part"
  mv "$vm/memory.part" "$vm/memory"
  sleep "$MACOS_VM_MEMORY_PAUSE" &
  nap=$!
  wait "$nap"
done
