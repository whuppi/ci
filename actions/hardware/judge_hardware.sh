#!/usr/bin/env bash
# Holds a Linux host against what the machine it boots needs of the processor
# (`musts` of tool/support_matrix/data/places.json), before anything is fetched: a
# host that cannot run it is red here and not after its system of 77 GB.
#
# The machine is the row's virtual_mac; for a row that boots one by its own macos-vm
# key, every machine that key boots. `has` words are the kernel's flag words, or a
# level of the table (x86-64-v3, x86-64-v4).
#
# Input by environment:
#   ROW_VIRTUAL_MAC  the machine of the table that runs the row, or empty
#   ROW_MACOS_VM     the row's macos-vm key (x64 or arm64), or empty
# Overrides for the offline test (judge_hardware_test.sh): PLACES_FILE, MACHINE_PROC
# (default /proc), and a stub of uname on PATH.
#
# Usage: judge_hardware.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
places="${PLACES_FILE:-$here/../../tool/support_matrix/data/places.json}"
proc="${MACHINE_PROC:-/proc}"
machine="${ROW_VIRTUAL_MAC:-}"
arch="${ROW_MACOS_VM:-}"

[ "$(uname -s)" = Linux ] || exit 0  # passes: a machine is booted by a Linux host alone
[ -n "$machine$arch" ] || exit 0  # passes: the row boots no machine
[ -f "$places" ] || { echo "::error::hardware: the table of places $places is missing" >&2; exit 1; }

musts="$(jq -r --arg m "$machine" --arg a "$arch" '
  (.levels // {}) as $levels
  | [ .machines | to_entries[]
      | select(if $m != "" then .key == $m else .value.keys["macos-vm"] == $a end)
      | .value.musts.has // [] | .[] ]
  | unique | map($levels[.] // [.]) | add // [] | unique | join(" ")' "$places")"
[ -n "$musts" ] || exit 0  # passes: the machine asks nothing of the processor

flags="$(sed -n 's/^flags[[:space:]]*: *//p' "$proc/cpuinfo" 2>/dev/null | sed -n 1p)"
missing=""
for flag in $musts; do
  case " $flags " in *" $flag "*) ;; *) missing="$missing $flag" ;; esac
done
model="$(sed -n 's/^model name[[:space:]]*: *//p' "$proc/cpuinfo" 2>/dev/null | sed -n 1p)"
if [ -n "$missing" ]; then
  echo "::error::hardware: the machine ${machine:-macos-vm $arch} needs has=${missing# }: not met; this runner is ${model:-a processor that gives no name}" >&2
  exit 1
fi
echo "hardware: the machine ${machine:-macos-vm $arch} needs has=$musts: met"
