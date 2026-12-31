#!/usr/bin/env bash
# Proves restore_cache.sh offline, on archives that save_cache.sh put in a stub registry (fixtures/oras).
#
# Tests: restore_cache.sh cache_lib.sh
#
# Covers: the same key is a hit; another key is a miss without fallback, with no download, and
# hit=false with it; every failure (no answer, a registry that hangs, a pull that fails or hangs, a
# torn archive, another format, an unpack that fails) is a miss with status 0; an archive with a
# member outside the paths, with .. or below its own link is refused before anything is unpacked.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
# A literal ~ in a path: the script under test expands it, never this shell.
tilde='~'

mkdir -p "$dir/bin" "$dir/store" "$dir/rt" "$dir/home"
cp "$here/fixtures/oras" "$dir/bin/oras"
chmod +x "$dir/bin/oras"
export PATH="$dir/bin:$PATH" HOME="$dir/home" ORAS_STORE="$dir/store" ORAS_LOG="$dir/calls" RUNNER_TEMP="$dir/rt"

# save <slot> <key> <paths>: an archive in the stub registry.
save() {
  REF="localhost:1/p/cache:$1" PACKAGE=p/cache STATE="$dir/none" INPUTS_KEY="$2" INPUTS_PATH="$3" REF_PROTECTED=true \
    ACTOR=a TOKEN=t bash "$here/save_cache.sh" > "$dir/save.out" 2>&1 || fail "save: $(cat "$dir/save.out")"
  grep '^saved ' "$dir/save.out" > /dev/null || fail "nothing was saved: $(cat "$dir/save.out")"
}
# restore <slot> <key> <fallback> <paths> [VAR=value...]: hit in $hit, output in $dir/out.
restore() {
  local slot="$1" key="$2" fallback="$3" paths="$4"
  shift 4
  : > "$dir/calls"; rm -f "$dir/result"
  env REF="localhost:1/p/cache:$slot" STATE="$dir/state" INPUTS_KEY="$key" INPUTS_FALLBACK="$fallback" INPUTS_PATH="$paths" \
    RESULT_FILE="$dir/result" "$@" bash "$here/restore_cache.sh" > "$dir/out" 2>&1 || fail "a restore exited $?: $(cat "$dir/out")"
  hit="$(sed -n 's/^hit=//p' "$dir/result")"
  [ ! -e "$dir/rt/registry-cache-restore" ] || fail "the work folder was left behind"
}
# missed <case> <words of the output>: a miss that left no state and unpacked nothing.
missed() {
  [ -z "$hit" ] || fail "$1: hit is '$hit', wanted a miss"
  [ ! -e "$dir/state" ] || fail "$1: a miss left a state file"
  [ ! -e "$HOME/kept" ] || fail "$1: a miss unpacked something"
  grep -F -- "$2" "$dir/out" > /dev/null || fail "$1: no '$2' in: $(cat "$dir/out")"
}
fill() { mkdir -p "$HOME/kept/sub"; echo hello > "$HOME/kept/sub/a.txt"; }
gone() { rm -rf "$HOME/kept"; }

fill
# A key of any length, and paths with ~, a comment and a glob.
key="k-$(printf '%0300d' 1)/x:y z"
paths="$tilde/kept   # what is kept
$tilde/none*"
save slot "$key" "$paths"

gone
restore slot "$key" false "$paths"
[ "$hit" = true ] || fail "the same key: hit '$hit': $(cat "$dir/out")"
[ "$(cat "$HOME/kept/sub/a.txt")" = hello ] || fail "the file did not come back"
grep -E '^true [0-9]+$' "$dir/state" > /dev/null || fail "the state is $(cat "$dir/state")"
grep -E '^age=[0-9]+$' "$dir/result" > /dev/null || fail "no age in the result"
ok "the same key is a hit: the files come back, and the state says so"

gone
restore slot "${key}2" false "$paths"
missed "another key" "has another key"
if grep 'oras pull' "$dir/calls" > /dev/null; then fail "another key without fallback was downloaded"; fi
ok "another key without fallback is a miss, and nothing is downloaded"
restore slot "${key}2" true "$paths"
[ "$hit" = false ] && [ -f "$HOME/kept/sub/a.txt" ] || fail "fallback: hit '$hit'"
grep -E '^false ' "$dir/state" > /dev/null || fail "fallback: the state is not false"
ok "another key with fallback is used, and is not exact"

gone
restore empty "$key" true "$paths"
missed "an empty slot" "no cache for localhost:1/p/cache:empty"
restore slot "$key" true "$paths" ORAS_FAIL=fetch
missed "no answer" "::warning::registry-cache: the registry gave no answer"
restore slot "$key" true "$paths" ORAS_FAIL=pull
missed "a failed pull" "::warning::registry-cache: the pieces of"
restore slot "$key" true "$paths" ORAS_FAIL=torn-pull
missed "a torn archive" "cannot be read"
restore slot "$key" true "$paths" ORAS_FAIL=hang-fetch REGISTRY_CACHE_ASK_LIMIT=1
missed "a registry that hangs" "did not end in 1 seconds"
restore slot "$key" true "$paths" ORAS_FAIL=hang-pull REGISTRY_CACHE_PULL_LIMIT=1
missed "a pull that hangs" "did not end in 1 seconds"
ok "an empty slot, no answer, a failed pull, a torn archive and a registry that hangs are each a miss with status 0"

digest="$(cat "$dir/store/slot")"
cp "$dir/store/$digest.d/manifest" "$dir/manifest"
jq '.annotations["io.whuppi.ci-cache.format"] = "2"' "$dir/manifest" > "$dir/store/$digest.d/manifest"
restore slot "$key" true "$paths"
missed "another format" "a miss"
jq '.layers[0].annotations["org.opencontainers.image.title"] = "../evil"' "$dir/manifest" > "$dir/store/$digest.d/manifest"
restore slot "$key" true "$paths"
missed "a strange piece" "which is no piece of an archive"
ok "an archive of another format, or with a piece of another name, is a miss"

fill
echo out > "$HOME/outside.txt"
save wide k "$tilde/kept $tilde/outside.txt"
gone; rm "$HOME/outside.txt"
restore wide k true "$tilde/kept"
missed "a member outside" "outside.txt' is outside the paths of this cache"
[ ! -e "$HOME/outside.txt" ] || fail "the member outside the paths was unpacked"
fill
save climb k "$tilde/kept/sub/../../kept"
gone
restore climb k true "$tilde/kept"
missed "a member with .." "is outside the paths of this cache"
ok "an archive with a member outside the paths, or with .., is refused before anything is unpacked"

# An archive that makes a link and then writes through it: two archives' members in one list.
mkdir -p "$HOME/kept" "$dir/target"
ln -s "$dir/target" "$HOME/kept/way"
tar --posix -cPf "$dir/link.tar" "$HOME/kept/way"
rm "$HOME/kept/way"; mkdir "$HOME/kept/way"; echo evil > "$HOME/kept/way/evil.txt"
tar --posix -rPf "$dir/link.tar" "$HOME/kept/way/evil.txt"
save linked k "$tilde/kept"
gone
digest="$(cat "$dir/store/linked")"
rm "$dir/store/$digest.d/files/"*
gzip -c "$dir/link.tar" > "$dir/store/$digest.d/files/cache.tgz.aaa"
jq '.layers = [{annotations: {"org.opencontainers.image.title": "cache.tgz.aaa"}}]' "$dir/store/$digest.d/manifest" > "$dir/manifest"
cp "$dir/manifest" "$dir/store/$digest.d/manifest"
restore linked k true "$tilde/kept"
missed "a member below a link" "lies below a link of the archive"
[ ! -e "$dir/target/evil.txt" ] || fail "a member was written through the link"
ok "an archive with a member below its own link is refused"

# A tar that lists and cannot unpack: what it wrote is removed.
real_tar="$(command -v tar)"
cat > "$dir/bin/tar" <<STUB
#!/usr/bin/env bash
case " \$* " in *" -xPf "*) "$real_tar" "\$@"; exit 1 ;; esac
exec "$real_tar" "\$@"
STUB
chmod +x "$dir/bin/tar"
fill
save fresh k "$tilde/kept"
gone
restore fresh k true "$tilde/kept"
missed "an unpack that fails" "could not be unpacked, and what it wrote was removed"
ok "an unpack that fails is a miss, and what it wrote is gone"

echo "restore_cache_test: all cases pass"
