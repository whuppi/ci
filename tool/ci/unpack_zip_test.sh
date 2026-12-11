#!/usr/bin/env bash
# Proves tool/ci/unpack_zip.sh offline: a wrong argument count, a missing zip,
# a whole archive and one member unpacked with the machine's own unzip, the
# refusal when the tar.exe path is forced on a machine that is not Windows,
# and the exact tar.exe call a fake Windows folder records. The real
# tar.exe path is proven on Windows by the unpack-zip job of self-check.yml.
# Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/unpack_zip.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$dir/src"
printf 'first\n' > "$dir/src/one.txt"
printf 'second\n' > "$dir/src/two.txt"
(cd "$dir/src" && python3 -m zipfile -c "$dir/a.zip" one.txt two.txt)

# 1. no arguments
code=0
bash "$script" 2>/dev/null || code=$?
[ "$code" -eq 2 ] || fail "no arguments: exit $code, want 2"
echo "ok: no arguments exits 2"

# 2. a zip that does not exist
code=0
bash "$script" "$dir/missing.zip" "$dir/x" 2> "$dir/err" || code=$?
[ "$code" -eq 1 ] || fail "missing zip: exit $code, want 1"
grep -q "no such file" "$dir/err" || fail "missing zip: no 'no such file' in stderr"
echo "ok: a missing zip exits 1"

# 3. the whole zip into a new folder
if command -v unzip >/dev/null 2>&1; then
  bash "$script" "$dir/a.zip" "$dir/all"
  [ "$(cat "$dir/all/one.txt")" = first ] || fail "whole zip: one.txt wrong"
  [ "$(cat "$dir/all/two.txt")" = second ] || fail "whole zip: two.txt wrong"
  echo "ok: the whole zip is unpacked into a new folder"

  # 4. one member
  bash "$script" "$dir/a.zip" "$dir/one" one.txt
  [ "$(cat "$dir/one/one.txt")" = first ] || fail "one member: one.txt wrong"
  [ ! -e "$dir/one/two.txt" ] || fail "one member: two.txt was unpacked"
  echo "ok: one member is unpacked alone"
else
  echo "note: no unzip on this machine; cases 3 and 4 are skipped"
fi

# 5. the tar path forced on a machine with no Windows
code=0
env -u SYSTEMROOT UNPACK_ZIP_FORCE=tar bash "$script" "$dir/a.zip" "$dir/forced" 2> "$dir/err" || code=$?
[ "$code" -eq 1 ] || fail "forced tar: exit $code, want 1"
grep -q "no Windows tar.exe" "$dir/err" || fail "forced tar: no 'no Windows tar.exe' in stderr"
echo "ok: a forced tar with no Windows exits 1"

# 6. a fake Windows
mkdir -p "$dir/win/System32" "$dir/bin"
cat > "$dir/win/System32/tar.exe" <<'STUB'
#!/usr/bin/env bash
echo "$*" > "$CALLS"
STUB
chmod +x "$dir/win/System32/tar.exe"
cat > "$dir/bin/cygpath" <<'STUB'
#!/usr/bin/env bash
echo "${@: -1}"
STUB
chmod +x "$dir/bin/cygpath"
code=0
CALLS="$dir/calls" SYSTEMROOT="$dir/win" UNPACK_ZIP_FORCE=tar PATH="$dir/bin:$PATH" \
  bash "$script" "$dir/a.zip" "$dir/fake" one.txt || code=$?
[ "$code" -eq 0 ] || fail "fake Windows: exit $code, want 0"
want="-xf $dir/a.zip -C $dir/fake one.txt"
[ "$(cat "$dir/calls")" = "$want" ] || fail "fake Windows: got '$(cat "$dir/calls")', want '$want'"
echo "ok: a fake Windows gets tar.exe -xf <zip> -C <dest> <member>"
echo "unpack_zip_test: all cases pass"
