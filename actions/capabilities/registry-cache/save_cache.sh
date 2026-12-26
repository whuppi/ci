#!/usr/bin/env bash
# Archives the listed paths and pushes them to the registry under the exact
# key's tag, then re-points the fallback tag at it.
#
# The registry-cache capability's save phase. An exact hit on restore means the key
# already exists with these bytes, so nothing is saved. Failing to save is a
# warning, never a red job: the build already happened. A missing
# `packages: write` on the caller lands there. A path that can hold a
# credential is refused by name, and that one is an error.
#
# The offline test (save_cache_test.sh) puts stub `oras`, `zstd` and `cygpath`
# programs first on PATH, and sets HOME; there is no other override.
#
# On a pull request from a fork (REGISTRY_CACHE_FORK=true) GitHub lowers the
# token to read, so nothing is saved.
#
# Usage: REF=<ref> FALLBACK_REF=<ref or empty> STATE=<file> INPUTS_PATH=<paths, any whitespace between>
#        INPUTS_KEY=<key> INPUTS_NAME=<family> RUNNER_TEMP=<folder> [REGISTRY_CACHE_FORK=true] save_cache.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

if [ "${REGISTRY_CACHE_FORK:-}" = true ]; then
  echo "registry-cache: a pull request from a fork has a read-only token, so $INPUTS_NAME is not saved"
  exit 0  # passes: a fork's token cannot write, which the line above says
fi

# An exact hit means this key already exists with these bytes.
if [ -f "$STATE" ] && [ "$(cat "$STATE")" = true ]; then echo "exact hit on restore — nothing to save"; exit 0; fi  # passes: the key already holds these bytes
tmp="$RUNNER_TEMP"
if command -v cygpath >/dev/null 2>&1; then tmp="$(cygpath -u "$RUNNER_TEMP")"; fi
work="$tmp/registry-cache-save"; rm -rf "$work"; mkdir -p "$work"
manifest="$work/manifest.txt"; : > "$manifest"
while IFS= read -r p; do
  [ -n "$p" ] || continue
  p="${p/#\~/$HOME}"
  case "$p" in
    *.ssh*|*credentials*|*.netrc*|*.gnupg*|*.docker/config.json*)
      echo "::error::registry-cache: refusing to archive a credential-bearing path: $p" >&2; exit 1 ;;
  esac
  if command -v cygpath >/dev/null 2>&1; then p="$(cygpath -u "$p")"; fi
  # Globs are expanded here, not by tar.
  for m in $p; do
    [ -e "$m" ] && printf '%s\n' "$m" >> "$manifest"
  done
done <<< "$(list_words "$(sed 's/#.*//' <<< "$INPUTS_PATH")")"
if [ ! -s "$manifest" ]; then echo "::warning::registry-cache: nothing to save for $INPUTS_NAME (no listed path exists)"; exit 0; fi  # passes: a cache is an optimisation, and the warning names what it did not save
# Windows: store symlink TARGETS (-h). Git-bash tar cannot create
# symlinks on extract (the Flutter SDK has a few), and an archive
# is only ever restored on the OS that saved it (the key names it).
deref=""; command -v cygpath >/dev/null 2>&1 && deref="-h"
if command -v zstd >/dev/null 2>&1; then
  archive="$work/cache.tzst"; tar --posix $deref -cPf - --files-from "$manifest" | zstd -T0 -3 -q -o "$archive"
  media=application/vnd.whuppi.ci-cache.tar+zstd
else
  archive="$work/cache.tgz"; tar --posix $deref -cPf - --files-from "$manifest" | gzip -6 > "$archive"
  media=application/vnd.whuppi.ci-cache.tar+gzip
fi
size=$(du -h "$archive" | cut -f1)
# Failing to save is a warning, never a red job — the build already
# happened. A missing `packages: write` on the caller lands here.
if ( cd "$work" && oras push "$REF" \
      --artifact-type application/vnd.whuppi.ci-cache.v1 \
      --annotation "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --annotation "io.whuppi.ci-cache.key=$INPUTS_KEY" \
      --annotation "io.whuppi.ci-cache.family=$INPUTS_NAME" \
      "$(basename "$archive"):$media" >/dev/null ); then
  echo "saved $size to $REF"
  if [ -n "$FALLBACK_REF" ]; then
    oras tag "$REF" "${FALLBACK_REF##*:}" >/dev/null && echo "fallback tag now points here: $FALLBACK_REF"
  fi
else
  echo "::warning::registry-cache: push to $REF failed (does the job grant packages: write?)"
fi
rm -rf "$work"
