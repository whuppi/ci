#!/usr/bin/env bash
# Proves check_round_trip.sh offline: the save stage makes the fixture with its sha inside the
# folder; the restore stage passes on a restored tree that matches, and fails on a miss and on a
# changed file; an unknown stage is a usage error. HOME points at a scratch folder.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

export HOME="$dir/home"
mkdir -p "$HOME"
cd "$dir"

bash "$here/check_round_trip.sh" save > "$dir/save.out" 2>&1 || fail "save stage failed: $(cat "$dir/save.out")"
[ -f "$HOME/.selfcheck-cache/nested/blob.bin" ] || fail "save made no fixture"
[ -f "$HOME/.selfcheck-cache/expected.sha" ] || fail "save did not put the sha inside the folder"
ok "save makes the fixture, sha inside the folder"

# A restored tree: the save's folder, kept as it is for the restore stage.
cp -R "$HOME/.selfcheck-cache" "$dir/kept"
rm -rf "$HOME/.selfcheck-cache"
cp -R "$dir/kept" "$HOME/.selfcheck-cache"
REGISTRY_CACHE_HIT=true bash "$here/check_round_trip.sh" restore > "$dir/restore.out" 2>&1 || fail "restore of a matching tree failed: $(cat "$dir/restore.out")"
ok "restore passes on a matching tree"

rm -rf "$HOME/.selfcheck-cache"
cp -R "$dir/kept" "$HOME/.selfcheck-cache"
printf 'changed' >> "$HOME/.selfcheck-cache/nested/blob.bin"
status=0
REGISTRY_CACHE_HIT=true bash "$here/check_round_trip.sh" restore > "$dir/changed.out" 2>&1 || status=$?
[ "$status" -ne 0 ] || fail "restore passed on a changed file"
ok "restore fails on a changed file"

rm -rf "$HOME/.selfcheck-cache"
cp -R "$dir/kept" "$HOME/.selfcheck-cache"
status=0
REGISTRY_CACHE_HIT=false bash "$here/check_round_trip.sh" restore > "$dir/miss.out" 2>&1 || status=$?
[ "$status" -ne 0 ] || fail "restore passed on a miss"
ok "restore fails on a miss"

status=0
bash "$here/check_round_trip.sh" nonsense > "$dir/usage.out" 2>&1 || status=$?
[ "$status" -eq 2 ] || fail "an unknown stage did not exit 2"
grep -F "usage: check_round_trip.sh save|restore|restore-fallback" "$dir/usage.out" > /dev/null || fail "no usage line"
ok "an unknown stage is a usage error"

echo "check_round_trip_test: all cases pass"
