#!/usr/bin/env bash
# One stage of the registry-cache round trip of whuppi/ci's own checks, on the machine the row gave it.
#
# save: makes the fixture the family's save archives. The sha file is in the folder, so the
#       archive carries the value the restore must match. The save itself is the row's save
#       step, after this target.
# restore: the row's setup restored the exact key the save wrote, on a machine of its own;
#       the restored tree is checked against the sha it carries.
# restore-fallback: the key is one no save wrote, so the setup restored the fallback tag;
#       the restored tree is checked for the marker.
#
# The row's env file gives REGISTRY_CACHE_HIT (the setup's restore result).
#
# Usage: check_round_trip.sh save|restore|restore-fallback
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$HOME/.selfcheck-cache"

case "${1:-}" in
  save)
    bash "$here/make_cache_fixture.sh" "$dir" "$dir/expected.sha"
    ;;
  restore)
    REGISTRY_CACHE_DIR="$dir" REGISTRY_CACHE_SHA_FILE="$dir/expected.sha" bash "$here/check_registry_cache.sh" exact
    ;;
  restore-fallback)
    REGISTRY_CACHE_DIR="$dir" bash "$here/check_registry_cache.sh" fallback
    ;;
  *)
    echo "usage: check_round_trip.sh save|restore|restore-fallback" >&2
    exit 2
    ;;
esac
