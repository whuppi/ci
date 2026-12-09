#!/usr/bin/env bash
# Unpacks a zip archive on any CI runner, with or without `unzip`.
#
# GitHub's Windows image of 2026-12-07 moved Git for Windows to a build whose
# bash has no `unzip`, so a step that called it died with "unzip: command not
# found". Windows itself ships tar.exe (bsdtar) in System32, and that tar reads
# zip archives. The `tar` that Git bash finds first on PATH is GNU tar, which
# does not, so this script calls System32's tar.exe by its full path. Where
# `unzip` exists it is used, so Linux and macOS steps are unchanged.
#
# Run by every capability that unpacks a download (chrome, fvm, oci-cache,
# debug-ssh); tool/ci/unpack_zip_test.sh proves it offline, and the
# unpack-zip job of self-check.yml proves the Windows path.
#
# Usage: tool/ci/unpack_zip.sh <zip> <dest-dir> [member]
# Prints nothing on success and exits with the extractor's exit code.
# UNPACK_ZIP_FORCE=tar skips `unzip` even when it exists, so a test can take
# the Windows path on any machine.
set -euo pipefail

if [ $# -lt 2 ] || [ $# -gt 3 ]; then
  echo "usage: $0 <zip> <dest-dir> [member]" >&2
  exit 2
fi

zip="$1"
dest="$2"
member="${3:-}"

[ -f "$zip" ] || { echo "unpack_zip: no such file: $zip" >&2; exit 1; }
mkdir -p "$dest"

if [ "${UNPACK_ZIP_FORCE:-}" != tar ] && command -v unzip >/dev/null 2>&1; then
  if [ -n "$member" ]; then
    exec unzip -qo "$zip" "$member" -d "$dest"
  fi
  exec unzip -qo "$zip" -d "$dest"
fi

win_tar=""
if [ -n "${SYSTEMROOT:-}" ] && command -v cygpath >/dev/null 2>&1; then
  win_tar="$(cygpath -u "$SYSTEMROOT")/System32/tar.exe"
fi

if [ -n "$win_tar" ] && [ -x "$win_tar" ]; then
  zip_w="$(cygpath -w "$zip")"
  dest_w="$(cygpath -w "$dest")"
  if [ -n "$member" ]; then
    exec "$win_tar" -xf "$zip_w" -C "$dest_w" "$member"
  fi
  exec "$win_tar" -xf "$zip_w" -C "$dest_w"
fi

echo "unpack_zip: no unzip on PATH and no Windows tar.exe" >&2
exit 1
