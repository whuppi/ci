#!/usr/bin/env bash
# Fails unless every running process that has the translator mapped has the pinned one.
#
# install_translator.sh puts our library into the unpacked release and writes its checksum.
# x86Sim may keep copies elsewhere, so what counts is what the processes have mapped: this
# reads each process's maps and hashes the mapped file through /proc/<pid>/map_files, which
# is the file in memory also when its path has changed. No process with the translator is a
# failure too, since the check would then say nothing. With no checksum written, no
# translator is pinned and there is nothing to check.
#
# Overrides for the offline test (check_translator_test.sh):
#   X86SIM_TMP       the folder of the state folder (default RUNNER_TEMP)
#   X86SIM_PROC      the folder of the processes (default /proc)
#   X86SIM_AS_ROOT   the command that reads another process's files as root; set and empty
#                    runs it as the caller (default sudo)
#
# Usage: check_translator.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

die() {
  echo "::error::x86sim: $*" >&2
  exit 1
}

state="${X86SIM_TMP:-${RUNNER_TEMP:?}}/x86sim"
[ -f "$state/translator.sha256" ] || exit 0  # passes: no translator is pinned
want="$(cat "$state/translator.sha256")"
proc="${X86SIM_PROC:-/proc}"
as_root="$(as_root X86SIM)"

seen=0
others=0
for maps in "$proc"/[0-9]*/maps; do
  folder="${maps%/maps}"
  # A process that ends between the listing and the read has no maps left: nothing to say.
  line="$($as_root awk '$6 ~ "/libarm64jit[.]so$" { print $1, $6; exit }' "$maps" 2> /dev/null)" || continue
  [ -n "$line" ] || continue
  range="${line%% *}" path="${line#* }"
  got="$($as_root openssl dgst -sha256 -r "$folder/map_files/$range" 2> /dev/null | cut -d' ' -f1)" || continue
  [ -n "$got" ] || continue
  seen=$((seen + 1))
  [ "$got" != "$want" ] || continue
  others=$((others + 1))
  name="$($as_root cat "$folder/comm" 2> /dev/null)" || name="?"
  echo "x86sim: process ${folder##*/} has another translator mapped (${got:0:16}), not the pinned one (${want:0:16}): $name, from $path"
done
[ "$seen" -gt 0 ] || die "no process has the translator mapped, so it cannot be told which one runs"
[ "$others" -eq 0 ] || die "$others of $seen processes have another translator mapped than the pinned one (the lines above)"
echo "x86sim: $seen processes run the pinned translator"
