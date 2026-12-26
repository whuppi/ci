#!/usr/bin/env bash
# Tests: tool/ci/release.sh
# Proves --update-tag-hashes offline: a hash hook that answers something that is
# no sha256, or fails, and a package with no asset_hashes.dart, each fail the
# step, and the tag is never moved.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
# gh: the Release exists and holds one asset with a digest.
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *--silent*) exit 0 ;;
  *) printf 'a.so\tsha256:%064d\n' 1 ;;
esac
STUB
chmod +x "$dir/bin/gh"

pkg="$dir/pkg"
mkdir -p "$pkg/lib/src/hook" "$pkg/tool/ci"
printf '  // --- GENERATED HASHES START ---\n  // --- GENERATED HASHES END ---\n' > "$pkg/lib/src/hook/asset_hashes.dart"
printf 'name: demo_pkg\n' > "$pkg/pubspec.yaml"
git -C "$pkg" init -q
git -C "$pkg" add -A
git -C "$pkg" -c user.name=t -c user.email=t@t commit -qm one
git -C "$pkg" tag v1.0.0

status=0
run() {  # runs the mode in the package; its output is in $dir/out
  status=0
  (cd "$pkg" && PATH="$dir/bin:$PATH" GITHUB_REPOSITORY=whuppi/demo_pkg \
    bash "$here/tool/ci/release.sh" --update-tag-hashes v1.0.0) > "$dir/out" 2>&1 || status=$?
}
unmoved() { [ "$(git -C "$pkg" rev-parse v1.0.0)" = "$(git -C "$pkg" rev-parse HEAD)" ] || fail "the tag moved"; }

printf 'release_extra_asset_hashes() { printf "x\\tnothex\\n"; }\n' > "$pkg/tool/ci/release_hooks.sh"
run
[ "$status" != 0 ] || fail "a hash that is no sha256 passed: $(cat "$dir/out")"
grep -qF 'produced a non-sha256 for x' "$dir/out" || fail "the bad hash is not named: $(cat "$dir/out")"
unmoved
ok "a hook that gives no sha256 fails the step"

printf 'release_extra_asset_hashes() { return 3; }\n' > "$pkg/tool/ci/release_hooks.sh"
run
[ "$status" != 0 ] || fail "a failing hook passed: $(cat "$dir/out")"
grep -qF 'release_extra_asset_hashes of tool/ci/release_hooks.sh failed' "$dir/out" || fail "the failing hook is not named: $(cat "$dir/out")"
unmoved
ok "a hook that fails fails the step"

rm "$pkg/tool/ci/release_hooks.sh" "$pkg/lib/src/hook/asset_hashes.dart"
run
[ "$status" != 0 ] || fail "a missing asset_hashes.dart passed: $(cat "$dir/out")"
grep -qF 'there is no lib/src/hook/asset_hashes.dart' "$dir/out" || fail "the missing file is not named: $(cat "$dir/out")"
unmoved
ok "a missing hash file fails the step"

echo "release_hashes_test: all cases pass"
