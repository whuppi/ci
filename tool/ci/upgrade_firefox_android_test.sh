#!/usr/bin/env bash
# Tests: tool/ci/upgrade.sh
# Proves, offline, the Firefox for Android block of tool/ci/upgrade.sh: a copy
# of the script runs with a stub curl that names 9.9.9 as the latest Firefox
# release and serves a body of its own for each asset address.
#   apply            FIREFOX_ANDROID_VERSION and the two hashes (x86_64 and
#                    arm64-v8a) are moved, each to the hash of its own APK
#   asset failure    a release whose arm64-v8a APK cannot be fetched moves
#                    nothing of Firefox for Android and the run exits nonzero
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

# gh answers nothing, so no other tool has a release to bump. curl answers the
# list of Firefox versions on standard output, and writes the address it was
# asked for as the body of a download, so each APK has a hash of its own;
# NO_ASSET names an address part that fails.
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
url="" out="" prev=""
for a in "$@"; do
  [ "$prev" = -o ] && out="$a"
  prev="$a"
  case "$a" in http*) url="$a" ;; esac
done
[ -z "${NO_ASSET:-}" ] || case "$url" in *"$NO_ASSET"*) exit 22 ;; esac
case "$url" in
  *product-details.mozilla.org/1.0/firefox_versions.json) printf '{"LATEST_FIREFOX_VERSION":"9.9.9"}'; exit 0 ;;
esac
[ -z "$out" ] || printf '%s' "$url" > "$out"
STUB
chmod +x "$dir/bin/gh" "$dir/bin/curl"

hash_of() { printf '%s' "$1" | shasum -a 256 | sed 's/ .*//'; }
pin() { sed -n "s/^$1=\"\(.*\)\"$/\1/p" "$dir/repo/tool/versions.env"; }
run() {  # mode; sets $status
  status=0
  env PATH="$dir/bin:$PATH" bash "$dir/repo/tool/ci/upgrade.sh" "$1" > "$dir/out" 2> "$dir/err" || status=$?
}
base="https://archive.mozilla.org/pub/fenix/releases/9.9.9/android"

cp "$root/tool/versions.env" "$dir/repo/tool/"
run check
grep -F "firefox-android: " "$dir/out" | grep -F "9.9.9" | grep -F "2 APKs" > /dev/null || { cat "$dir/out" "$dir/err" >&2; fail "check does not report the Firefox for Android bump"; }
cmp -s "$root/tool/versions.env" "$dir/repo/tool/versions.env" || fail "check wrote versions.env"
ok "check reports the Firefox for Android bump and writes nothing"

cp "$root/tool/versions.env" "$dir/repo/tool/"
run apply
[ "$(pin FIREFOX_ANDROID_VERSION)" = 9.9.9 ] || { cat "$dir/out" "$dir/err" >&2; fail "apply: FIREFOX_ANDROID_VERSION is $(pin FIREFOX_ANDROID_VERSION)"; }
[ "$(pin FIREFOX_ANDROID_SHA256_X86_64)" = "$(hash_of "$base/fenix-9.9.9-android-x86_64/fenix-9.9.9.multi.android-x86_64.apk")" ] || fail "apply: the x86_64 hash"
[ "$(pin FIREFOX_ANDROID_SHA256_ARM64_V8A)" = "$(hash_of "$base/fenix-9.9.9-android-arm64-v8a/fenix-9.9.9.multi.android-arm64-v8a.apk")" ] || fail "apply: the arm64-v8a hash"
ok "apply moves FIREFOX_ANDROID_VERSION and both hashes, each to the hash of its own APK"

cp "$root/tool/versions.env" "$dir/repo/tool/"
NO_ASSET=arm64-v8a run apply
[ "$status" != 0 ] || fail "apply: a missing arm64-v8a APK exited 0"
[ "$(pin FIREFOX_ANDROID_VERSION)" = "$(sed -n 's/^FIREFOX_ANDROID_VERSION="\(.*\)"$/\1/p' "$root/tool/versions.env")" ] || fail "apply: a missing APK still moved FIREFOX_ANDROID_VERSION"
cat "$dir/out" "$dir/err" | grep -F "firefox-android: 9.9.9 available but an APK download failed" > /dev/null || { cat "$dir/out" "$dir/err" >&2; fail "apply: no error naming the failed APK"; }
ok "apply with an arm64-v8a APK that cannot be fetched moves nothing and exits nonzero"
echo "upgrade_firefox_android_test: all cases pass"
