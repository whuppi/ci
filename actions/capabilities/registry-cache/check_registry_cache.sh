#!/usr/bin/env bash
# Checks what the registry-cache capability restored after a save and a wipe.
#
# The check of the registry-cache capability, run by the registry-cache job of
# self-check.yml after each restore phase of a round trip that
# make_cache_fixture.sh began. It reads the capability's cache-hit result, which
# write_result puts in the run's env file as REGISTRY_CACHE_HIT.
#   exact     the restore by the exact key: cache-hit is true, the marker is
#             there, and the random file has the SHA-256 that was recorded. The
#             folder is then removed, so the fallback restore starts from
#             nothing.
#   fallback  the restore by the floating tag after an exact miss: cache-hit is
#             false (the fallback is never an exact hit) and the marker is there.
# It fails with `::error::registry-cache: <what was wanted and what was found>`.
#
# Env: REGISTRY_CACHE_HIT       the capability's cache-hit output
#      REGISTRY_CACHE_DIR       the restored folder
#      REGISTRY_CACHE_SHA_FILE  the file make_cache_fixture.sh wrote the SHA-256 to
#                          (exact only)
#
# Usage: check_registry_cache.sh exact|fallback
set -euo pipefail

die() {
  echo "::error::registry-cache: $*" >&2
  exit 1
}

# sha256sum on Linux and Git bash, shasum on macOS; fed on stdin.
sum256() { if command -v sha256sum > /dev/null 2>&1; then sha256sum; else shasum -a 256; fi; }

[ "$#" -eq 1 ] || die "usage: check_registry_cache.sh exact|fallback"
mode="$1"
hit="${REGISTRY_CACHE_HIT:-}"
dir="${REGISTRY_CACHE_DIR:-}"
[ -n "$dir" ] || die "REGISTRY_CACHE_DIR is not set"

case "$mode" in
  exact)
    [ "$hit" = true ] || die "the exact restore must report cache-hit true, it reported '$hit'"
    [ -n "${REGISTRY_CACHE_SHA_FILE:-}" ] || die "REGISTRY_CACHE_SHA_FILE is not set"
    [ "$(cat "$dir/marker.txt")" = hello ] || die "marker.txt did not come back with 'hello'"
    got="$(sum256 < "$dir/nested/blob.bin" | cut -d' ' -f1)"
    want="$(cat "$REGISTRY_CACHE_SHA_FILE")"
    [ "$got" = "$want" ] || die "nested/blob.bin came back with SHA-256 $got, it was saved with $want"
    echo "exact round-trip OK"
    rm -rf "$dir"
    ;;
  fallback)
    [ "$hit" = false ] || die "the fallback restore must not report an exact hit, it reported '$hit'"
    [ "$(cat "$dir/marker.txt")" = hello ] || die "marker.txt did not come back with 'hello'"
    echo "fallback round-trip OK"
    ;;
  *) die "unknown mode '$mode', use exact or fallback" ;;
esac
