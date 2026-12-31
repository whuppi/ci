#!/usr/bin/env bash
# Proves save_cache.sh offline, with a stub registry (fixtures/oras) and a stub gh.
#
# Covers: nothing is saved from a ref that is not protected; a young exact hit saves nothing and an
# old one does; a path that can hold a credential is refused; an archive is cut into pieces; the
# token is in no argument; a 429 waits and is asked again, five times at most; a failed or hanging
# push is a warning; a package that is not public gets no archive, and a missing one a few bytes.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
# A literal ~ in a path: the script under test expands it, never this shell.
tilde='~'

mkdir -p "$dir/bin" "$dir/store" "$dir/rt" "$dir/home/kept"
cp "$here/fixtures/oras" "$dir/bin/oras"
# gh api <path> --jq .visibility: the word in $dir/visibility, a 404 for missing, or no end.
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
word="$(cat "$VISIBILITY")"
case "$word:$2" in
  hang:*) exec sleep 60 ;;
  broken:*) echo "gh: HTTP 500" >&2; exit 1 ;;
  missing:* | *:orgs/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *) echo "$word" ;;
esac
STUB
chmod +x "$dir/bin/oras" "$dir/bin/gh"
export PATH="$dir/bin:$PATH" HOME="$dir/home" ORAS_STORE="$dir/store" ORAS_LOG="$dir/calls" RUNNER_TEMP="$dir/rt" VISIBILITY="$dir/visibility"
head -c 300000 /dev/urandom > "$HOME/kept/blob"

# save <expected exit> [VAR=value...]: output in $dir/out, calls in $dir/calls.
save() {
  local want="$1" got=0
  shift
  : > "$dir/calls"
  env REF=localhost:1/p/cache:slot PACKAGE=p/cache STATE="$dir/state" INPUTS_KEY=k INPUTS_PATH="$tilde/kept" REF_PROTECTED=true \
    ACTOR=me TOKEN=s3cret REGISTRY_CACHE_RETRY_PAUSE=0 "$@" bash "$here/save_cache.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || fail "exit $got, wanted $want: $(cat "$dir/out")"
  [ ! -e "$dir/rt/registry-cache-save" ] || fail "the work folder was left behind"
}
pushes() { grep -c '^oras push' "$dir/calls" || true; }
says() { grep -F -- "$1" "$dir/out" > /dev/null || fail "no '$1' in: $(cat "$dir/out")"; }

for word in false ""; do
  save 0 REF_PROTECTED="$word"
  [ ! -s "$dir/calls" ] || fail "a ref that is not protected called the registry: $(cat "$dir/calls")"
  says "this ref is not protected"
done
ok "a ref that is not protected saves nothing and asks the registry nothing"

save 0
[ "$(pushes)" = 1 ] || fail "$(pushes) pushes, wanted 1"
says "in 1 piece(s)"
grep -F -- 'io.whuppi.ci-cache.key=k' "$dir/calls" > /dev/null || fail "the key is no annotation"
if grep -F s3cret "$dir/calls" > /dev/null; then fail "the token is an argument"; fi
save 0 REGISTRY_CACHE_PIECE_BYTES=100000
if grep -F 'in 1 piece(s)' "$dir/out" > /dev/null; then fail "the archive was not cut: $(cat "$dir/out")"; fi
ok "an archive is pushed with its key as an annotation, in pieces when it is large, and the token is in no argument"

echo "true 3600" > "$dir/state"
save 0
[ "$(pushes)" = 0 ] || fail "a young exact hit was saved again"
echo "true $((8 * 86400))" > "$dir/state"
save 0
[ "$(pushes)" = 1 ] || fail "an exact hit of 8 days was not saved again"
echo "false 3600" > "$dir/state"
save 0
[ "$(pushes)" = 1 ] || fail "an archive of another key was not replaced"
rm "$dir/state"
ok "an exact hit younger than 7 days saves nothing; an older one and another key's archive are replaced"

for bad in "$tilde/.ssh/id" /x/.cargo/credentials.toml "$tilde/.netrc" "$tilde/.gnupg" "$tilde/.docker/config.json"; do
  save 1 INPUTS_PATH="$tilde/kept $bad"
  says "::error::registry-cache: refusing to archive a credential-bearing path"
  [ "$(pushes)" = 0 ] || fail "$bad: something was pushed"
done
save 0 INPUTS_PATH="$tilde/none"
says "no listed path exists"
ok "a path that can hold a credential is refused, and no path at all is a warning"

echo 2 > "$dir/busy"
save 0 ORAS_BUSY="$dir/busy"
[ "$(pushes)" = 3 ] || fail "$(pushes) pushes after two answers 429, wanted 3"
says "saved "
echo 1 > "$dir/busy"
save 0 ORAS_BUSY="$dir/busy" ORAS_AFTER=886.07ms
says "push 2 of 6 in 1 seconds"
echo 1 > "$dir/busy"
save 0 ORAS_BUSY="$dir/busy" ORAS_AFTER=0.4s
says "push 2 of 6 in 1 seconds"
echo 9 > "$dir/busy"
save 0 ORAS_BUSY="$dir/busy"
[ "$(pushes)" = 6 ] || fail "$(pushes) pushes, wanted 6"
says "::warning::registry-cache: the push to localhost:1/p/cache:slot was answered 429 6 times"
ok "a 429 waits the time it names and is asked again, five times at most"

save 0 ORAS_FAIL=push
says "::warning::registry-cache: the push to localhost:1/p/cache:slot failed"
save 0 ORAS_FAIL=hang-push REGISTRY_CACHE_PUSH_LIMIT=1
says "did not end in 1 seconds"
ok "a push that fails or hangs is a warning"

ghcr=REF=ghcr.io/p/cache:slot
echo public > "$dir/visibility"
save 0 "$ghcr"
says "saved "
echo private > "$dir/visibility"
save 0 "$ghcr"
[ "$(pushes)" = 0 ] || fail "a private package was given an archive"
says "https://github.com/users/p/packages/container/cache/settings"
echo missing > "$dir/visibility"
save 0 "$ghcr"
[ "$(pushes)" = 1 ] && grep -F 'readme.txt:text/plain' "$dir/calls" > /dev/null || fail "a missing package: $(cat "$dir/calls")"
says "is not public, so nothing is saved to it"
echo broken > "$dir/visibility"
save 0 "$ghcr"
[ "$(pushes)" = 0 ] || fail "an unknown package was given an archive"
echo hang > "$dir/visibility"
save 0 "$ghcr" REGISTRY_CACHE_VISIBILITY_LIMIT=1
[ "$(pushes)" = 0 ] || fail "a package GitHub did not answer for was given an archive"
says "did not say whether the package p/cache is public"
ok "only a public package gets an archive: a missing one gets a few bytes, and the warning links its settings"

echo "save_cache_test: all cases pass"
