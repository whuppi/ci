#!/usr/bin/env bash
# Proves check_unpack_zip.sh offline, with stubs for the unpacker.
#
# The check decides what a correct unpacker leaves behind. Covers: an unpacker
# that unpacks the whole zip and one member alone passes, and is called with the
# tar path forced; an unpacker that fails fails the check; wrong contents fail;
# a member call that unpacks the other file too fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# A stub for unpack_zip.sh: unpacks with Python, as the real one does with
# tar.exe. STUB_MODE changes one thing it does wrong.
cat > "$dir/unpacker.sh" <<'STUB'
#!/usr/bin/env bash
[ "${UNPACK_ZIP_FORCE:-}" = tar ] || { echo "the tar path was not forced" >&2; exit 1; }
[ "${STUB_MODE:-}" != fail ] || exit 1
zip="$1"; dest="$2"; member="${3:-}"
mkdir -p "$dest"
if [ -n "$member" ] && [ "${STUB_MODE:-}" != everything ]; then
  python3 -m zipfile -e "$zip" "$dest.all"
  cp "$dest.all/$member" "$dest/$member"
else
  python3 -m zipfile -e "$zip" "$dest"
fi
[ "${STUB_MODE:-}" != wrong ] || echo other > "$dest/one.txt"
STUB

# run <STUB_MODE>: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  STUB_MODE="$1" CHECK_UNPACK_ZIP_SCRIPT="$dir/unpacker.sh" \
    bash "$here/check_unpack_zip.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

expect_error() {  # <case> <words the error must hold>
  [ "$status" = 1 ] || fail "$1 exited $status, expected 1: $(cat "$dir/err")"
  grep -F "::error::unpack-zip: $2" "$dir/err" > /dev/null || fail "$1: the error lacks '$2': $(cat "$dir/err")"
}

run right
[ "$status" = 0 ] || fail "a right unpacker exited $status: $(cat "$dir/err")"
grep -F "unpacked the whole zip and one member" "$dir/out" > /dev/null || fail "no success line: $(cat "$dir/out")"
ok "an unpacker that leaves the whole zip and one member alone passes, with the tar path forced"

run fail
expect_error "an unpacker that fails" "unpacking the whole zip failed"
ok "an unpacker that fails fails the check"

run wrong
expect_error "wrong contents" "out/one.txt is not 'first'"
ok "an unpacker that leaves wrong contents fails"

run everything
expect_error "a member call that unpacks everything" "one-only/two.txt was unpacked, only one.txt was asked for"
ok "a member call that unpacks the other file too fails"

echo "check_unpack_zip_test: all cases pass"
