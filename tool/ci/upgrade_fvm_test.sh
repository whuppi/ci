#!/usr/bin/env bash
# Tests: tool/ci/upgrade.sh
# Proves, offline, the fvm block of tool/ci/upgrade.sh: a copy of the script
# runs with a stub gh that reports one newer fvm release and a stub curl that
# serves a body of its own for each asset address.
#   apply            FVM_VERSION and the five hashes (linux x64 and arm64, macOS
#                    arm64 and x64, Windows x64) are moved, each to the hash of
#                    its own asset
#   asset failure    a release whose linux-arm64 asset cannot be fetched moves
#                    nothing and the run exits nonzero
#   check            reports the bump and writes nothing
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/repo/tool/ci" "$dir/repo/actions/capabilities/ios-simulator" "$dir/bin"
cp "$root/actions/capabilities/ios-simulator/runtimes.txt" "$dir/repo/actions/capabilities/ios-simulator/"
cp "$here/upgrade.sh" "$here/upgrade_lib.sh" "$here/lib.sh" "$dir/repo/tool/ci/"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# gh answers the latest fvm release as 9.9.9 and nothing for every other
# repository, so the other blocks of the script have nothing to bump.
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *leoafarias/fvm*) echo 9.9.9 ;; esac
STUB
# curl writes the address it was asked for as the body of the download, so each
# asset has a hash of its own; NO_ASSET names an address part that fails.
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
url="" out="" prev=""
for a in "$@"; do
  [ "$prev" = -o ] && out="$a"
  prev="$a"
  case "$a" in http*) url="$a" ;; esac
done
[ -z "${NO_ASSET:-}" ] || case "$url" in *"$NO_ASSET"*) exit 22 ;; esac
[ -z "$out" ] || printf '%s' "$url" > "$out"
STUB
chmod +x "$dir/bin/gh" "$dir/bin/curl"

hash_of() { printf '%s' "$1" | shasum -a 256 | sed 's/ .*//'; }
pin() { sed -n "s/^$1=\"\(.*\)\"$/\1/p" "$dir/repo/tool/versions.env"; }
run() {  # mode; sets $status
  status=0
  env PATH="$dir/bin:$PATH" bash "$dir/repo/tool/ci/upgrade.sh" "$1" > "$dir/out" 2> "$dir/err" || status=$?
}
base="https://github.com/leoafarias/fvm/releases/download/9.9.9"

cp "$root/tool/versions.env" "$dir/repo/tool/"
run check
grep -F "fvm: " "$dir/out" | grep -F "9.9.9" | grep -F "5 sha256" > /dev/null || { cat "$dir/out" "$dir/err" >&2; fail "check does not report the fvm bump with 5 sha256"; }
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env" || fail "check wrote versions.env"
ok "check reports the fvm bump and writes nothing"

cp "$root/tool/versions.env" "$dir/repo/tool/"
run apply
[ "$(pin FVM_VERSION)" = 9.9.9 ] || { cat "$dir/out" "$dir/err" >&2; fail "apply: FVM_VERSION is $(pin FVM_VERSION)"; }
[ "$(pin FVM_SHA256_LINUX_X64)" = "$(hash_of "$base/fvm-9.9.9-linux-x64.tar.gz")" ] || fail "apply: the linux x64 hash"
[ "$(pin FVM_SHA256_LINUX_ARM64)" = "$(hash_of "$base/fvm-9.9.9-linux-arm64.tar.gz")" ] || fail "apply: the linux arm64 hash is $(pin FVM_SHA256_LINUX_ARM64)"
[ "$(pin FVM_SHA256_MACOS_ARM64)" = "$(hash_of "$base/fvm-9.9.9-macos-arm64.tar.gz")" ] || fail "apply: the macOS arm64 hash"
[ "$(pin FVM_SHA256_MACOS_X64)" = "$(hash_of "$base/fvm-9.9.9-macos-x64.tar.gz")" ] || fail "apply: the macOS x64 hash"
[ "$(pin FVM_SHA256_WINDOWS_X64)" = "$(hash_of "$base/fvm-9.9.9-windows-x64.zip")" ] || fail "apply: the Windows x64 hash"
ok "apply moves FVM_VERSION and all five hashes, each to the hash of its own asset"

cp "$root/tool/versions.env" "$dir/repo/tool/"
NO_ASSET=linux-arm64 run apply
[ "$status" != 0 ] || fail "apply: a missing linux-arm64 asset exited 0"
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env" || fail "apply: a missing asset still moved FVM_VERSION"
cat "$dir/out" "$dir/err" | grep -F "fvm: 9.9.9 available but an asset download failed" > /dev/null || { cat "$dir/out" "$dir/err" >&2; fail "apply: no error naming the failed asset"; }
ok "apply with a linux-arm64 asset that cannot be fetched moves nothing and exits nonzero"
echo "upgrade_fvm_test: all cases pass"
