#!/usr/bin/env bash
# Proves restore_cache.sh offline. A stub oras serves archives the test builds, a stub
# tar can pose as GNU tar, and a stub cygpath poses as Git bash on Windows;
# nothing reaches a registry. Covers:
#   an exact hit (gzip archive, zstd archive), a fallback hit, a miss with and
#   without a fallback, a registry entry that holds no archive, an archive that
#   cannot be extracted (a miss and a warning, never a failure), the GNU-only
#   --no-overwrite-dir flag, the Windows work folder through cygpath, the result
#   file, the state file and the removal of the work folder
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/serve" "$dir/rt"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

real_tar=$(command -v tar)
have_zstd=false; if command -v zstd >/dev/null 2>&1; then have_zstd=true; fi

# --- the archives the stub oras serves -----------------------------------

mkdir -p "$dir/payload/sub"
echo "hello" > "$dir/payload/marker.txt"
echo "nested" > "$dir/payload/sub/nested.txt"
"$real_tar" -cPf - "$dir/payload" | gzip -6 > "$dir/serve/cache.tgz"
if $have_zstd; then "$real_tar" -cPf - "$dir/payload" | zstd -q -3 -o "$dir/serve/cache.tzst"; fi
echo "this is not an archive" > "$dir/serve/broken.tgz"
rm -rf "$dir/payload"

# oras pull <ref> -o <dir>: serves $SERVE/<file> for a ref listed in SERVE_MAP
# ("ref=file" words); any other ref fails. Every call is logged.
cat > "$dir/bin/oras" <<'STUB'
#!/usr/bin/env bash
echo "oras $*" >> "$ORDER_LOG"
[ "$1" = pull ] || exit 2
ref="$2"; out="$4"
for pair in ${SERVE_MAP:-}; do
  if [ "${pair%%=*}" = "$ref" ]; then
    file="${pair#*=}"
    [ "$file" = none ] && exit 0
    cp "$SERVE/$file" "$out/cache.${file##*.}"
    exit 0
  fi
done
exit 1
STUB
# tar: logs its arguments, answers --version as GNU tar when GNU_TAR is set, and
# drops --no-overwrite-dir, which bsdtar does not know, before it runs the real one.
cat > "$dir/bin/tar" <<STUB
#!/usr/bin/env bash
if [ "\$1" = --version ]; then
  if [ -n "\${GNU_TAR:-}" ]; then echo "tar (GNU tar) 1.35"; else echo "bsdtar 3.5.3"; fi
  exit 0
fi
echo "tar \$*" >> "\$ORDER_LOG"
args=()
for a in "\$@"; do [ "\$a" = --no-overwrite-dir ] || args+=("\$a"); done
exec "$real_tar" "\${args[@]}"
STUB
# cygpath -u <path>: answers a path of its own, so a test sees the work folder move.
printf '#!/usr/bin/env bash\necho "$CYG_ROOT"\n' > "$dir/bin/cygpath"
chmod +x "$dir/bin/oras" "$dir/bin/tar"
chmod +x "$dir/bin/cygpath"
# cygpath is only on PATH for the Windows case: it is moved in and out.
mv "$dir/bin/cygpath" "$dir/cygpath.stub"

# --- running the script --------------------------------------------------

# run <SERVE_MAP> [VAR=value...]: runs restore_cache.sh with REF=ref-exact and
# FALLBACK_REF=ref-fallback (empty with NO_FALLBACK=1); the exit status must be 0.
# Output in $dir/out, order log in $dir/order, result in $dir/result, state in
# $dir/state.
run() {
  local map="$1" fb=ref-fallback
  shift
  if [ "${NO_FALLBACK:-}" = 1 ]; then fb=""; fi
  : > "$dir/order"; : > "$dir/out"; rm -f "$dir/result" "$dir/state"
  env ORDER_LOG="$dir/order" SERVE="$dir/serve" SERVE_MAP="$map" REF=ref-exact FALLBACK_REF="$fb" \
    STATE="$dir/state" RUNNER_TEMP="$dir/rt" RESULT_FILE="$dir/result" PATH="$dir/bin:$PATH" "$@" \
    bash "$here/restore_cache.sh" > "$dir/out" 2>&1 || { cat "$dir/out" >&2; fail "restore exited non-zero for: $map"; }
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
# gone / back: the payload is wiped before a run and must be back after it.
gone() { rm -rf "$dir/payload"; }
back() {
  [ "$(cat "$dir/payload/marker.txt" 2>/dev/null)" = hello ] && [ "$(cat "$dir/payload/sub/nested.txt" 2>/dev/null)" = nested ] \
    || fail "$1: the payload did not come back"
}
result_is() { # result_is <hit>
  [ "$(cat "$dir/result")" = "hit=$1" ] || { cat "$dir/result" >&2; fail "result file is not hit=$1"; }
  [ "$(cat "$dir/state")" = "$1" ] || fail "state file is not $1"
}

# --- hits ----------------------------------------------------------------

gone
run "ref-exact=cache.tgz"
back "exact gzip"
result_is true
grep -E "^restored [0-9.]+[BKMG]? from ref-exact \(exact: true\)$" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "exact hit line"; }
[ ! -d "$dir/rt/registry-cache-restore" ] || fail "the work folder was left behind"
hasnt "$dir/order" "ref-fallback"
ok "exact hit, gzip archive: files restored, hit=true in the result and the state file, the work folder removed, the fallback not pulled"

if $have_zstd; then
  gone
  run "ref-exact=cache.tzst"
  back "exact zstd"
  result_is true
  ok "exact hit, zstd archive: files restored"
else
  echo "skipped: exact hit with a zstd archive (no zstd on this machine)"
fi

gone
run "ref-fallback=cache.tgz"
back "fallback"
result_is false
has "$dir/out" "(exact: false)"
has "$dir/out" "from ref-fallback"
has "$dir/order" "oras pull ref-exact -o"
ok "fallback hit: the exact ref is tried first, the files are restored, hit=false"

# --- misses --------------------------------------------------------------

gone
run ""
result_is false
[ "$(cat "$dir/out")" = "no cache for ref-exact or ref-fallback" ] || { cat "$dir/out" >&2; fail "miss line"; }
[ ! -d "$dir/payload" ] || fail "a miss restored something"
NO_FALLBACK=1 run ""
[ "$(cat "$dir/out")" = "no cache for ref-exact" ] || { cat "$dir/out" >&2; fail "miss line without a fallback"; }
[ "$(grep -c '^oras pull' "$dir/order")" = 1 ] || { cat "$dir/order" >&2; fail "more than one pull without a fallback"; }
ok "a miss prints the refs it tried, restores nothing, and sets hit=false; without a fallback only the exact ref is tried"

run "ref-exact=none"
result_is false
has "$dir/out" "::warning::registry-cache: ref-exact holds no archive; treating as miss"
ok "a registry entry without an archive is a miss with a warning"

gone
run "ref-exact=broken.tgz"
result_is false
has "$dir/out" "::warning::registry-cache: could not extract ref-exact — treating as a miss ("
[ ! -d "$dir/rt/registry-cache-restore" ] || fail "the work folder was left behind after a failed extract"
ok "an archive that cannot be extracted is a miss with a warning, never a failure"

# --- tar flags and Windows -----------------------------------------------

gone
run "ref-exact=cache.tgz" GNU_TAR=1
has "$dir/order" "tar --no-overwrite-dir -xPf -"
back "GNU tar"
gone
run "ref-exact=cache.tgz"
has "$dir/order" "tar -xPf -"
hasnt "$dir/order" "--no-overwrite-dir"
ok "GNU tar gets --no-overwrite-dir; any other tar does not"

gone
mkdir -p "$dir/cyg"
cp "$dir/cygpath.stub" "$dir/bin/cygpath"; chmod +x "$dir/bin/cygpath"
run "ref-exact=cache.tgz" CYG_ROOT="$dir/cyg"
rm -f "$dir/bin/cygpath"
has "$dir/order" "oras pull ref-exact -o $dir/cyg/registry-cache-restore"
back "cygpath"
ok "with cygpath on PATH the work folder is the converted RUNNER_TEMP"

run "ref-exact=cache.tgz" RESULT_FILE=
[ ! -e "$dir/result" ] || fail "a result file with RESULT_FILE empty"
[ "$(cat "$dir/state")" = true ] || fail "no state file with RESULT_FILE empty"
ok "with no result file named, the state file is still written"
echo "restore_cache_test: all cases pass"
