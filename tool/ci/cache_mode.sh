#!/usr/bin/env bash
# Turns a row's `cache` key into what the row's cache steps do.
#
#   off    restores nothing, saves nothing
#   read   restores
#   save   restores, then saves
#   write  restores nothing, saves: a build from nothing that replaces the archives
#   auto   save on a protected ref, read anywhere else (the default)
#
# A save from a ref that is not protected writes nothing, whatever the mode: the
# capability that stores the archives refuses it.
#
# Result lines, appended to the file RESULT_FILE names:
#   restore=<true|false>
#   save=<true|false>
#   system=<the runner's system and architecture, as an archive's name holds them>
#
# Usage: ROW_CACHE=<mode> REF_PROTECTED=<true|false> RUNNER_OS=<os> RUNNER_ARCH=<arch>
#        RESULT_FILE=<file> cache_mode.sh
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/capability_lib.sh"

mode="$ROW_CACHE"
if [ "$mode" = auto ]; then
  if [ "${REF_PROTECTED:-}" = true ]; then mode="save"; else mode="read"; fi
fi
case "$mode" in
  off)   restore=false save=false ;;
  read)  restore=true  save=false ;;
  save)  restore=true  save=true ;;
  write) restore=false save=true ;;
  *) echo "::error::row: cache is auto, off, read, save or write, not '$mode'" >&2; exit 1 ;;
esac
write_result restore "$restore"
write_result save "$save"
write_result system "$(runner_system)"
echo "cache: $ROW_CACHE (restore: $restore, save: $save)"
