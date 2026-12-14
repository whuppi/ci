#!/usr/bin/env bash
# Tests: tool/ci/upgrade.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/repo/tool/ci" "$dir/bin"
cp "$root/tool/versions.env" "$dir/repo/tool/"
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
  *channel-rust-stable.toml) body='[pkg.cargo]\nversion = "0.101.0 (abc123 2026-01-01)"\n\n[pkg.rust]\nversion = "9.9.10 (abc123 2026-01-01)"\n' ;;
  *release-stable.toml) body="schema-version = '1'\nversion = '9.9.9'\n" ;;
  *rustup-init.sha256) body="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  rustup-init" ;;
  *rustup-init) body="$url" ;;
  *repository2-3.xml) body='<remotePackage path="cmdline-tools;24.0"><remotePackage path="cmdline-tools;99.1"><remotePackage path="cmdline-tools;100.0-alpha01"><remotePackage path="cmdline-tools;latest">\n' ;;
  *) body="" ;;
esac
if [ "$out" = - ] || [ -z "$out" ]; then printf '%b' "$body"; else printf '%b' "$body" > "$out"; fi
STUB
chmod +x "$dir/bin/"*

run() { env PATH="$dir/bin:$PATH" bash "$dir/repo/tool/ci/upgrade.sh" "$1" >"$dir/out" 2>"$dir/err" || status=$?; }
status=0
run check
grep -F "rustup-init: 1.29.3 -> 9.9.9" "$dir/out" >/dev/null
grep -F "rust: 1.90.0 -> 9.9.10" "$dir/out" >/dev/null
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env"
echo "ok: check reports rustup-init drift without writing"
echo "ok: check reports Rust toolchain drift without writing"
grep -F "android-cmdline-tools: 24.0 -> 99.1" "$dir/out" >/dev/null
echo "ok: check reports the newest released Command-line Tools, never an alpha or latest"

status=0
run apply
[ "$status" -ne 0 ]
grep -F "rustup-init: 9.9.9 available but its download failed" "$dir/out" "$dir/err" >/dev/null
echo "ok: apply refuses an unpublished hash"
echo "upgrade_rustup_test: all cases pass"
