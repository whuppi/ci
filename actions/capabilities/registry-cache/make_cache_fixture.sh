#!/usr/bin/env bash
# Makes the folder a round trip of the registry-cache capability saves and restores.
#
# The folder holds a nested 3 MB random file and a marker file; the SHA-256 of
# the random file goes to a second file, so check_registry_cache.sh can tell after
# the restore that the bytes came back exactly. The random file is large enough
# to make the archive a real upload, and random so no layer is shared with an
# earlier run.
#
# Usage: make_cache_fixture.sh <folder> <sha file>
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <folder> <sha file>" >&2
  exit 2
fi
dir="$1"
sha_file="$2"

# sha256sum on Linux and Git bash, shasum on macOS; fed on stdin.
sum256() { if command -v sha256sum > /dev/null 2>&1; then sha256sum; else shasum -a 256; fi; }

mkdir -p "$dir/nested"
head -c 3000000 /dev/urandom > "$dir/nested/blob.bin"
echo "hello" > "$dir/marker.txt"
sum256 < "$dir/nested/blob.bin" | cut -d' ' -f1 > "$sha_file"
echo "cache fixture made in $dir"
