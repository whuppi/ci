#!/usr/bin/env bash
# Checks a save and a restore of the registry-cache capability against a registry on this machine.
#
# `make check-registry-cache`, on a machine where the capability installed oras. A run of a pull
# request holds no token that can write a package, so the real scripts, the real oras and the
# system's own tar run against registry_server.py. What ghcr.io itself does is not proven here.
#
# It fails with `::error::registry-cache: <what was wanted>` unless:
#   - a save from a ref that is not protected writes nothing
#   - a save in several pieces comes back whole on the same key, however long the key is
#   - another key is a miss without fallback, and is used with it
#   - an archive with a member outside the named paths is refused
#   - a second save moves the slot to the new archive
#   - a slot nothing was saved to is a miss
#
# Usage: check_registry_cache.sh
: "${REGISTRY_CACHE_SERVER_LIMIT:=30}"   # seconds for the registry of this check to listen
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

die() {
  echo "::error::registry-cache: $*" >&2
  exit 1
}
command -v oras > /dev/null || die "oras is not on PATH; the capability installs it"
oras version | sed -n 1p

work="$(mktemp -d)"
server=""
trap '[ -z "$server" ] || { kill "$server" && wait "$server"; } 2> /dev/null || true; rm -rf "${work:?}"' EXIT
python=python3
command -v python3 > /dev/null 2>&1 || python=python
"$python" "$here/registry_server.py" "$work/port" &
server=$!
listens() { [ -s "$work/port" ]; }
WAIT_SUBJECT=registry-cache wait_until "$REGISTRY_CACHE_SERVER_LIMIT" 0.2 listens || die "the registry of this check did not start"
registry="localhost:$(cat "$work/port")"

data="$work/data"
long_key="key-$(printf '%0400d' 7)"
mkdir -p "$data/nested" "$work/runner"

# save <slot> <key> <protected> and restore <slot> <key> <fallback> <paths>: the two phases as
# the action runs them; restore sets hit.
save() {
  rm -f "$work/state"
  REF="$registry/check/cache:$1" PACKAGE=check/cache STATE="$work/state" INPUTS_PATH="$data" INPUTS_KEY="$2" \
    REF_PROTECTED="$3" ACTOR=check TOKEN=check RUNNER_TEMP="$work/runner" REGISTRY_CACHE_PIECE_BYTES=1000000 \
    bash "$here/save_cache.sh"
}
restore() {
  : > "$work/result"
  REF="$registry/check/cache:$1" STATE="$work/state" INPUTS_KEY="$2" INPUTS_FALLBACK="$3" INPUTS_PATH="$4" \
    RUNNER_TEMP="$work/runner" RESULT_FILE="$work/result" bash "$here/restore_cache.sh"
  hit="$(sed -n 's/^hit=//p' "$work/result")"
}
fill() {
  rm -rf "${data:?}"; mkdir -p "$data/nested"
  head -c 3000000 /dev/urandom > "$data/nested/blob.bin"
  echo hello > "$data/marker.txt"
  cp "$data/nested/blob.bin" "$work/wanted.bin"
}
came_back() {
  [ "$(cat "$data/marker.txt" 2> /dev/null)" = hello ] || die "$1: marker.txt did not come back"
  cmp -s "$data/nested/blob.bin" "$work/wanted.bin" || die "$1: the bytes that came back are not the saved ones"
}

fill
save open "$long_key" false
restore open "$long_key" false "$data"
[ -z "$hit" ] || die "a ref that is not protected wrote an archive"

save slot "$long_key" true
rm -rf "${data:?}"
restore slot "$long_key" false "$data"
[ "$hit" = true ] || die "the same key gave hit '$hit', wanted true"
came_back "the same key"

rm -rf "${data:?}"
restore slot "${long_key}8" false "$data"
[ -z "$hit" ] && [ ! -e "$data" ] || die "another key without fallback was used"
restore slot "${long_key}8" true "$data"
[ "$hit" = false ] || die "another key with fallback gave hit '$hit', wanted false"
came_back "fallback"

rm -rf "${data:?}"
restore slot "$long_key" false "$data/nested"
[ -z "$hit" ] && [ ! -e "$data" ] || die "an archive with a member outside the paths was unpacked"

fill
save slot next true
rm -rf "${data:?}"
restore slot next false "$data"
[ "$hit" = true ] || die "the second save did not move the slot"
came_back "the second save"

restore none next true "$data"
[ -z "$hit" ] || die "a slot that nothing was saved to gave hit '$hit'"
echo "registry-cache: the save and the restore are right"
