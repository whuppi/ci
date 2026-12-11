#!/usr/bin/env bash
# Proves make_cache_fixture.sh offline.
#
# The script decides nothing; the test proves what the round trip relies on:
# the folder holds the nested 3 MB file and the marker, the recorded SHA-256 is
# the file's own, two runs make different files, and a wrong argument count
# exits 2.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

bash "$here/make_cache_fixture.sh" "$dir/one" "$dir/one.sha" > /dev/null
[ "$(wc -c < "$dir/one/nested/blob.bin" | tr -d ' ')" = 3000000 ] || fail "blob.bin is not 3000000 bytes"
[ "$(cat "$dir/one/marker.txt")" = hello ] || fail "marker.txt does not hold hello"
ok "the folder holds a 3 MB nested file and the marker"

want="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$dir/one/nested/blob.bin")"
[ "$(cat "$dir/one.sha")" = "$want" ] || fail "the recorded SHA-256 is $(cat "$dir/one.sha"), the file's is $want"
ok "the recorded SHA-256 is the file's own"

bash "$here/make_cache_fixture.sh" "$dir/two" "$dir/two.sha" > /dev/null
[ "$(cat "$dir/one.sha")" != "$(cat "$dir/two.sha")" ] || fail "two runs made the same file"
ok "two runs make different files"

status=0
bash "$here/make_cache_fixture.sh" "$dir/x" > /dev/null 2> "$dir/err" || status=$?
[ "$status" = 2 ] || fail "one argument exited $status, expected 2"
ok "one argument exits 2"

echo "make_cache_fixture_test: all cases pass"
