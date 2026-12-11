#!/usr/bin/env bash
# Restores one cache archive from the registry: the exact key first, then the
# fallback tag.
#
# The registry-cache capability's restore phase. A cache that cannot be pulled or
# extracted is a miss, never a red job: the build that follows does not depend
# on it.
#
# Result: when RESULT_FILE names a file, it gets one line at the end,
#   hit=<true on an exact-key hit, false on a fallback hit or a miss>
# and the same word goes to the state file STATE, which the save phase reads.
#
# The offline test (restore_cache_test.sh) puts stub `oras`, `tar` and `cygpath`
# programs first on PATH; there is no other override.
#
# Usage: REF=<ref> FALLBACK_REF=<ref or empty> STATE=<file>
#        RUNNER_TEMP=<folder> [RESULT_FILE=<file>] restore_cache.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

# Windows: the work dir goes through cygpath so tar never sees a
# "D:/…" path (GNU tar reads that as host:path).
tmp="$RUNNER_TEMP"
if command -v cygpath >/dev/null 2>&1; then tmp="$(cygpath -u "$RUNNER_TEMP")"; fi
work="$tmp/registry-cache-restore"; rm -rf "$work"; mkdir -p "$work"
hit=false; used=""
if oras pull "$REF" -o "$work" >/dev/null 2>&1; then hit=true; used="$REF"
elif [ -n "$FALLBACK_REF" ] && oras pull "$FALLBACK_REF" -o "$work" >/dev/null 2>&1; then used="$FALLBACK_REF"
fi
if [ -n "$used" ]; then
  archive=$(find "$work" -maxdepth 1 -type f \( -name 'cache.tzst' -o -name 'cache.tgz' \) | sed -n 1p)
  [ -n "$archive" ] || { echo "::warning::registry-cache: $used holds no archive; treating as miss"; used=""; hit=false; }
fi
if [ -n "$used" ]; then
  size=$(du -h "$archive" | cut -f1)
  # Explicit pipes, not tar's --use-compress-program: GNU tar and
  # macOS bsdtar disagree on how that program is driven on extract.
  # A cache that cannot be extracted is a MISS, never a red job —
  # the build that follows does not depend on it.
  #
  # Directories that already exist keep their metadata. An archive
  # may land inside a tree the runner user can write into but does
  # not own (the hosted image's Android SDK root is root-owned):
  # GNU tar's final step restores each directory's mode and mtime,
  # which fails with EPERM on such a directory and turns a good
  # restore into a miss every run. GNU-only flag; bsdtar (macOS)
  # leaves existing directories alone already.
  keep_dirs=""
  if tar --version 2>/dev/null | grep "GNU tar" >/dev/null; then keep_dirs="--no-overwrite-dir"; fi
  if [ "${archive##*.}" = tzst ]; then
    zstd -d -c "$archive" | tar $keep_dirs -xPf - 2>"$work/tar.err" && ok=true || ok=false
  else
    gzip -d -c "$archive" | tar $keep_dirs -xPf - 2>"$work/tar.err" && ok=true || ok=false
  fi
  if [ "$ok" = true ]; then
    echo "restored $size from $used (exact: $hit)"
  else
    echo "::warning::registry-cache: could not extract $used — treating as a miss ($(head -c 300 "$work/tar.err" | tr '\n' ' '))"
    hit=false
  fi
else
  echo "no cache for $REF${FALLBACK_REF:+ or $FALLBACK_REF}"
fi
rm -rf "$work"
write_result hit "$hit"
mkdir -p "$(dirname "$STATE")"; printf '%s' "$hit" > "$STATE"
