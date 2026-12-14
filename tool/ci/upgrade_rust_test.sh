#!/usr/bin/env bash
# Tests: tool/ci/upgrade.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/repo/tool/ci" "$dir/bin"
cp "$here/upgrade.sh" "$here/upgrade_lib.sh" "$here/lib.sh" "$dir/repo/tool/ci/"

cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
url="" out=""
for a in "$@"; do
  [ "${prev:-}" = -o ] && out="$a"
  prev="$a"
  case "$a" in http*) url="$a" ;; esac
done
case "$url" in
  *channel-rust-stable.toml) body="$(cat "$RUST_MANIFEST")" ;;
  *) body="" ;;
esac
if [ "$out" = - ] || [ -z "$out" ]; then printf '%s\n' "$body"; else printf '%s\n' "$body" > "$out"; fi
STUB
chmod +x "$dir/bin/"*

run() { env PATH="$dir/bin:$PATH" bash "$dir/repo/tool/ci/upgrade.sh" "$1" >"$dir/out" 2>"$dir/err" || status=$?; }

# A fresh copy of the pins and a manifest for the stub to serve.
case_repo() {  # manifest text (printf %b escapes) -> a fresh repo and its manifest
  cp "$root/tool/versions.env" "$dir/repo/tool/versions.env"
  printf '%b' "$1" > "$dir/manifest"
  export RUST_MANIFEST="$dir/manifest"
}

# Cargo's version comes first in the real manifest; the toolchain's own table is read.
case_repo '[pkg.cargo]\nversion = "0.101.0 (abc123 2026-01-01)"\n\n[pkg.rust]\nversion = "1.91.0 (def456 2026-02-01)"\n'
status=0; run check
[ "$status" -eq 0 ]
grep -F "rust: 1.90.0 -> 1.91.0" "$dir/out" >/dev/null
! grep -F "0.101.0" "$dir/out" "$dir/err"
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env"
echo "ok: check reads the toolchain's own version, not Cargo's, and writes nothing"

status=0; run apply
[ "$status" -eq 0 ]
grep -Fx 'RUST_VERSION="1.91.0"' "$dir/repo/tool/versions.env" >/dev/null
echo "ok: apply writes the toolchain's own version"

case_repo '[pkg.cargo]\nversion = "0.101.0 (abc123 2026-01-01)"\n'
status=0; run apply
[ "$status" -eq 0 ]
! grep -E '^rust:' "$dir/out"
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env"
echo "ok: a manifest with no [pkg.rust] table changes nothing"

case_repo '[pkg.rust]\nversion = "1.89.0 (abc123 2026-01-01)"\n'
status=0; run apply
[ "$status" -eq 0 ]
grep -Fx "rust: pinned 1.90.0, upstream answers 1.89.0, which is lower: the pin is left" "$dir/out" >/dev/null
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env"
echo "ok: a lower toolchain answer is refused and the pin stays"

case_repo '[pkg.rust]\nversion = "1.91.0-beta.1 (abc123 2026-01-01)"\n'
status=0; run apply
[ "$status" -eq 0 ]
! grep -E '^rust:' "$dir/out"
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env"
echo "ok: a toolchain version that is not x.y.z is no answer"

echo "upgrade_rust_test: all cases pass"
