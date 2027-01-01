# shellcheck shell=bash
# The parts that the restore and the save of the registry-cache capability share. Sourced, never run.
#
#   CACHE_FORMAT              the number of the archive's format, an annotation of every
#                             archive. Bump it when the way an archive is made changes (tar
#                             flags, symlink handling, compression, the pieces): an archive of
#                             another number is a miss, and the next save replaces it.
#   posix_path <path>         the path as tar reads it: through cygpath on Windows, where GNU tar
#                             takes a drive letter for a host
#   cache_patterns <paths>    one path or glob per line: comments (#) dropped, ~ expanded, a
#                             leading ./ dropped, in the form tar reads
#
# Used by restore_cache.sh and save_cache.sh, after capability_lib.sh.

export CACHE_FORMAT=3

posix_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -u "$1"; else printf '%s\n' "$1"; fi
}

cache_patterns() {
  local p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    p="${p/#\~/$HOME}"
    p="${p#./}"
    posix_path "${p%/}"
  done <<< "$(list_words "$(sed 's/#.*//' <<< "$1")")"
}
