#!/usr/bin/env bash
# Proves save_cache.sh offline. A stub oras records what it is asked to push and tag
# and keeps the archive it was given; the PATH holds only the programs the
# script needs, so the test decides whether zstd exists. Nothing reaches a
# registry. Covers:
#   an exact hit saves nothing; a credential-bearing path is refused by name
#   (each of the five patterns) before anything is archived or pushed; the path
#   list (comments, blanks, trimming, ~, globs, a path that does not exist); the
#   zstd and the gzip archive with their media types; the push arguments; the
#   fallback tag; a failed push is a warning and the script still ends 0; the
#   symlink flag on Windows (cygpath); the work folder is removed
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/rt" "$dir/home"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

real_tar=$(command -v tar)
bash_bin=$(command -v bash)
have_zstd=false; if command -v zstd >/dev/null 2>&1; then have_zstd=true; fi

# --- the PATH the script runs with ---------------------------------------

# oras push <ref> --artifact-type .. --annotation .. <file:media>: logs, keeps the
# archive (its cwd holds it) as $PUSHED, fails when PUSH_FAIL is set.
# oras tag <ref> <tag>: logs.
cat > "$dir/oras.stub" <<'STUB'
#!/usr/bin/env bash
echo "oras $*" >> "$ORDER_LOG"
if [ "$1" = push ]; then
  [ -z "${PUSH_FAIL:-}" ] || exit 1
  for last; do :; done
  cp "${last%%:*}" "$PUSHED"
fi
exit 0
STUB
cat > "$dir/tar.stub" <<STUB
#!/usr/bin/env bash
echo "tar \$*" >> "\$ORDER_LOG"
exec "$real_tar" "\$@"
STUB
printf '#!/usr/bin/env bash\n[ "$1" = -u ] && shift\nprintf "%%s\\n" "$1"\n' > "$dir/cygpath.stub"
chmod +x "$dir/oras.stub" "$dir/tar.stub" "$dir/cygpath.stub"

# farm <folder> <zstd|nozstd> <cyg|nocyg>: a folder of the programs save_cache.sh calls.
farm() {
  mkdir -p "$1"
  local t
  for t in bash cat cp rm mkdir sed gzip du cut date basename dirname tr; do ln -s "$(command -v "$t")" "$1/$t"; done
  cp "$dir/oras.stub" "$1/oras"; cp "$dir/tar.stub" "$1/tar"
  if [ "$2" = zstd ]; then ln -s "$(command -v zstd)" "$1/zstd"; fi
  if [ "$3" = cyg ]; then cp "$dir/cygpath.stub" "$1/cygpath"; fi
}
farm "$dir/bin-gz" nozstd nocyg
farm "$dir/bin-cyg" nozstd cyg
if $have_zstd; then farm "$dir/bin-zst" zstd nocyg; fi

# --- the files to save ---------------------------------------------------

mkdir -p "$dir/home/cache/sub" "$dir/data"
echo "a" > "$dir/home/cache/a.txt"
echo "b" > "$dir/home/cache/sub/b.txt"
echo "one" > "$dir/data/one.log"
echo "two" > "$dir/data/two.log"
echo "keep" > "$dir/data/keep.txt"

# --- running the script --------------------------------------------------

# run <bin folder> <expected exit> <INPUTS_PATH text> [VAR=value...]: runs save_cache.sh with
# INPUTS_KEY=k1 INPUTS_NAME=fam REF=ref-exact FALLBACK_REF=ref:fb-tag (empty with NO_FALLBACK=1)
# and no state file. Output in $dir/out, the order log in $dir/order, the pushed
# archive in $dir/pushed.
run() {
  local binp="$1" want="$2" paths="$3" fb="reg/pkg:v2-fam-fb" got=0
  shift 3
  if [ "${NO_FALLBACK:-}" = 1 ]; then fb=""; fi
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/pushed"
  env -i HOME="$dir/home" PATH="$binp" ORDER_LOG="$dir/order" PUSHED="$dir/pushed" \
    REF=ref-exact FALLBACK_REF="$fb" STATE="$dir/state" INPUTS_PATH="$paths" INPUTS_KEY=k1 INPUTS_NAME=fam \
    RUNNER_TEMP="$dir/rt" "$@" \
    "$bash_bin" "$here/save_cache.sh" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
pushes() { grep -c '^oras push' "$dir/order" || true; }

# --- nothing to do -------------------------------------------------------

rm -f "$dir/state"
printf 'true' > "$dir/state"
run "$dir/bin-gz" 0 "$dir/data"
[ "$(cat "$dir/out")" = "exact hit on restore — nothing to save" ] || { cat "$dir/out" >&2; fail "exact hit line"; }
[ ! -s "$dir/order" ] || fail "an exact hit archived or pushed something"
ok "an exact hit on restore saves nothing"
rm -f "$dir/state"

run "$dir/bin-gz" 0 "$dir/data/missing.bin
# a comment line only"
has "$dir/out" "::warning::registry-cache: nothing to save for fam (no listed path exists)"
[ "$(pushes)" = 0 ] || fail "pushed with no existing path"
ok "no listed path exists: a warning, no push, the script ends 0"

# --- credential paths ----------------------------------------------------

tilde='~'
for bad in "$tilde/.ssh/id_ed25519" /x/.cargo/credentials.toml /home/u/.netrc /home/u/.gnupg "$tilde/.docker/config.json"; do
  expect="${bad/#\~/$dir/home}"
  run "$dir/bin-gz" 1 "$dir/data
$bad"
  has "$dir/out" "::error::registry-cache: refusing to archive a credential-bearing path: $expect"
  [ "$(pushes)" = 0 ] || fail "pushed with a credential path: $bad"
done
ok "each of the five credential patterns is refused by name, with ~ expanded, and nothing is pushed"

# --- the path list and the archive ---------------------------------------

run "$dir/bin-gz" 0 "$dir/data/keep.txt $tilde/cache/a.txt $dir/data/*.log"
"$real_tar" -tPzf "$dir/pushed" | sed 's#/$##' | sort > "$dir/listed"
want_list=$(printf '%s\n' "$dir/data/keep.txt" "$dir/home/cache/a.txt" "$dir/data/one.log" "$dir/data/two.log" | sort)
[ "$(cat "$dir/listed")" = "$want_list" ] || { cat "$dir/listed" >&2; fail "space-separated paths"; }
ok "paths separated by spaces are each a path, with ~ and globs expanded in every one"

list="   # a comment
$dir/data/*.log   # globbed
  ~/cache  

$dir/data/nope.txt"
run "$dir/bin-gz" 0 "$list"
[ "$(pushes)" = 1 ] || fail "expected one push"
"$real_tar" -tPzf "$dir/pushed" | sed 's#/$##' | sort > "$dir/listed"
want_list=$(printf '%s\n' "$dir/data/one.log" "$dir/data/two.log" "$dir/home/cache" "$dir/home/cache/a.txt" "$dir/home/cache/sub" "$dir/home/cache/sub/b.txt" | sort)
[ "$(cat "$dir/listed")" = "$want_list" ] || { cat "$dir/listed" >&2; fail "archive members"; }
ok "gzip: comments, blanks and spaces are dropped, ~ and globs expand, a missing path is skipped; the archive holds exactly the rest"
has "$dir/order" "oras push ref-exact --artifact-type application/vnd.whuppi.ci-cache.v1 --annotation org.opencontainers.image.created="
has "$dir/order" "--annotation io.whuppi.ci-cache.key=k1 --annotation io.whuppi.ci-cache.family=fam cache.tgz:application/vnd.whuppi.ci-cache.tar+gzip"
grep -E 'created=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$dir/order" >/dev/null || fail "created annotation shape"
has "$dir/order" "tar --posix -cPf - --files-from"
ok "gzip: the push arguments, the media type and the tar flags are the ones the capability used"
grep -E '^saved [0-9.]+[BKMG]? to ref-exact$' "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "saved line"; }
has "$dir/order" "oras tag ref-exact v2-fam-fb"
has "$dir/out" "fallback tag now points here: reg/pkg:v2-fam-fb"
[ ! -d "$dir/rt/registry-cache-save" ] || fail "the work folder was left behind"
ok "the fallback tag is re-pointed at the new archive, and the work folder is removed"

NO_FALLBACK=1 run "$dir/bin-gz" 0 "$dir/data/keep.txt"
hasnt "$dir/order" "oras tag"
ok "no fallback ref: no tag call"

if $have_zstd; then
  run "$dir/bin-zst" 0 "$dir/data/keep.txt"
  has "$dir/order" "cache.tzst:application/vnd.whuppi.ci-cache.tar+zstd"
  zstd -d -c "$dir/pushed" | "$real_tar" -tPf - | grep -F "$dir/data/keep.txt" >/dev/null || fail "zstd archive members"
  ok "zstd on PATH: a zstd archive with its media type"
else
  echo "skipped: the zstd archive (no zstd on this machine)"
fi

# --- failures and Windows ------------------------------------------------

run "$dir/bin-gz" 0 "$dir/data/keep.txt" PUSH_FAIL=1
has "$dir/out" "::warning::registry-cache: push to ref-exact failed (does the job grant packages: write?)"
hasnt "$dir/order" "oras tag"
[ ! -d "$dir/rt/registry-cache-save" ] || fail "the work folder was left behind after a failed push"
ok "a failed push is a warning, the fallback is not re-pointed, the script ends 0"

run "$dir/bin-cyg" 0 "$dir/data/keep.txt"
has "$dir/order" "tar --posix -h -cPf - --files-from"
ok "with cygpath on PATH tar stores symlink targets (-h)"
run "$dir/bin-gz" 0 "$dir/data/keep.txt" REGISTRY_CACHE_FORK=true
[ "$(cat "$dir/out")" = "registry-cache: a pull request from a fork has a read-only token, so fam is not saved" ] || { cat "$dir/out" >&2; fail "fork skip line"; }
[ ! -s "$dir/order" ] || fail "a fork's run archived or pushed something"
run "$dir/bin-gz" 0 "$dir/data/keep.txt" REGISTRY_CACHE_FORK=false
[ "$(pushes)" = 1 ] || fail "a run that is not a fork did not push"
ok "a pull request from a fork saves nothing, with one plain line"

echo "save_cache_test: all cases pass"
