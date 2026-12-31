#!/usr/bin/env bash
# Proves fetch_verified.sh offline, with a stub of curl that ends as the case says.
# Covers: a file with the pinned hash; a transfer that breaks off is made again, three
# times at most, each time from an empty file; a 404 and an address that does not
# resolve are not; a file with another hash is refused and deleted, and not fetched
# again; a missing pin is refused before any call; no option that curl 7.68, the curl of
# the linux-vm guest, does not know; a release asset whose download keeps breaking off
# comes through the GitHub API. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT
mkdir -p "$dir/bin"
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# One word of $STATE/ends a call, the last one for every call after it: ok, other (another
# file), or the exit code of a curl that failed after it had written a part of the file.
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >> "$STATE/calls"
dest=""
prev=""
for a in "$@"; do
  [ "$a" != --retry-all-errors ] || { echo "curl: option $a: is unknown" >&2; exit 2; }
  [ "$prev" != -o ] || dest="$a"
  prev="$a"
done
case "$*" in
  */releases/tags/*) echo '{"assets":[{"name":"tool.zip","id":7}]}'; exit 0 ;;
  */releases/assets/7*) printf 'the file' > "$dest"; exit 0 ;;
esac
n="$(grep -c . "$STATE/calls")"
end="$(awk -v n="$n" 'NR <= n { last = $0 } END { print last }' "$STATE/ends")"
case "$end" in
  ok) printf 'the file' > "$dest" ;;
  other) printf 'another file' > "$dest" ;;
  *) printf 'the ' >> "$dest"; echo "curl: ($end) it failed" >&2; exit "$end" ;;
esac
STUB
chmod +x "$dir/bin/curl"
pin="$(printf 'the file' | { sha256sum 2>/dev/null || shasum -a 256; } | awk '{ print $1 }')"

# fetch <ends, one word a call> [<url> [<pin>]]
fetch() {
  rm -rf "${dir:?}/state"
  mkdir -p "$dir/state"
  tr ' ' '\n' <<< "$1" > "$dir/state/ends"
  : > "$dir/state/calls"
  status=0
  env PATH="$dir/bin:$PATH" STATE="$dir/state" FETCH_PAUSE=0 GH_TOKEN='' GITHUB_TOKEN='' \
    bash "$here/fetch_verified.sh" "${2:-https://example.com/a.dmg}" "${3-$pin}" "$dir/state/file" > "$dir/out" 2>&1 || status=$?
  calls="$(grep -c . "$dir/state/calls" || true)"
}
# ends_with <name> <status> <calls>
ends_with() {
  [ "$status" = "$2" ] || fail "$1: exit $status, expected $2: $(cat "$dir/out")"
  [ "$calls" = "$3" ] || fail "$1: $calls calls, expected $3: $(cat "$dir/out")"
}

fetch ok
ends_with "a good file" 0 1
[ "$(cat "$dir/state/file")" = "the file" ] || fail "the file is not the one served"
ok "a file with the pinned hash"

for code in 18 35 52 55 56 92; do
  fetch "$code ok"
  ends_with "a transfer that ends with $code" 0 2
  grep -F "($code)" "$dir/out" > /dev/null || fail "curl's own words for $code are not printed: $(cat "$dir/out")"
done
fetch "56 56 56 ok"
ends_with "three transfers that break off" 0 4
[ "$(cat "$dir/state/file")" = "the file" ] || fail "a part of a broken transfer stayed in the file"
fetch 56
ends_with "a transfer that always breaks off" 1 4
grep -F "download failed" "$dir/out" > /dev/null || fail "the failure is not named: $(cat "$dir/out")"
ok "a transfer that breaks off is made again, three times at most"

fetch 22
ends_with "a 404" 1 1
fetch 6
ends_with "a name that does not resolve" 1 1
ok "an answer that is an error is not asked for again"

fetch other
ends_with "another file" 1 1
grep -F "HASH MISMATCH" "$dir/out" > /dev/null || fail "the mismatch is not named: $(cat "$dir/out")"
[ ! -e "$dir/state/file" ] || fail "a file with another hash is left behind"
fetch ok https://example.com/a.dmg ''
ends_with "no pin" 2 0
ok "another hash is refused and deleted, and a missing pin is refused before any call"

fetch 56 https://github.com/some/repo/releases/download/v1/tool.zip
ends_with "a release asset" 0 6
ok "a release asset that keeps breaking off comes through the GitHub API"

echo "fetch_verified_test: all cases pass"
