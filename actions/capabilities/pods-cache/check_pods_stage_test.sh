#!/usr/bin/env bash
# Proves check_pods_stage.sh offline, with stubs for fvm and pod on PATH.
# Covers: save passes when the build writes the committed lock and a Pods/Manifest.lock
# that resolves the same pods, and fails when it writes another lock, leaves no
# Pods/Manifest.lock or leaves one of another resolution; restore passes on a hit whose
# install adds nothing, and fails on a miss and on a pod install that brings a pod.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
# fvm: the build writes a lock that resolves other pods when STUB_LOCK_CHANGE is set, and the
# same pods under a newer CocoaPods (only the COCOAPODS: line differs) when STUB_POD_VERSION is set.
cat > "$dir/bin/fvm" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "flutter build macos --config-only")
    if [ -n "${STUB_LOCK_CHANGE:-}" ]; then echo "PODS:" > macos/Podfile.lock; fi
    if [ -n "${STUB_POD_VERSION:-}" ]; then
      grep -v '^COCOAPODS:' macos/Podfile.lock > macos/lock.tmp
      printf 'COCOAPODS: %s\n' "$STUB_POD_VERSION" >> macos/lock.tmp
      mv macos/lock.tmp macos/Podfile.lock
    fi
    echo "build output" ;;
esac
STUB
# pod install: prints CocoaPods' completion line, and a pod it installed when STUB_POD_NEW is set.
cat > "$dir/bin/pod" <<'STUB'
#!/usr/bin/env bash
[ -z "${STUB_POD_NEW:-}" ] || echo "Installing newpod (1.0)"
echo "Pod installation complete! There are 1 dependencies from the Podfile and 1 total pods installed."
STUB
chmod +x "$dir/bin/fvm" "$dir/bin/pod"

# A fresh app: the committed lock, and a Pods folder whose Manifest.lock is that lock.
fresh() {
  rm -rf "$dir/root"
  mkdir -p "$dir/root/example/macos/Pods"
  printf 'PODS:\n  - a (1.0)\n\nCOCOAPODS: 1.16.2\n' > "$dir/root/example/macos/Podfile.lock"
  cp "$dir/root/example/macos/Podfile.lock" "$dir/root/example/macos/Pods/Manifest.lock"
  echo pod > "$dir/root/example/macos/Pods/pod.txt"
}

# run <stage>: the stage in the app with the stubs on PATH; sets $status and $dir/out.
run() {
  status=0
  (cd "$dir/root" && PATH="$dir/bin:$PATH" RUNNER_TEMP="$dir" bash "$here/check_pods_stage.sh" "$@") > "$dir/out" 2>&1 || status=$?
}

fresh
run save
[ "$status" = 0 ] || fail "a save whose build keeps the lock exited $status: $(cat "$dir/out")"
ok "save passes when the build writes the committed lock"

fresh
rm -rf "$dir/root/example/macos/Pods"
run save
[ "$status" = 1 ] || fail "a save whose build left no Pods folder exited $status, expected 1: $(cat "$dir/out")"
grep -F "the build left no Pods/Manifest.lock at example/macos" "$dir/out" > /dev/null || fail "no missing Pods message: $(cat "$dir/out")"
ok "save fails when the build leaves no Pods/Manifest.lock, and says what is missing"

fresh
printf 'PODS:\n  - other (9.9)\n' > "$dir/root/example/macos/Pods/Manifest.lock"
run save
[ "$status" = 1 ] || fail "a save whose Pods/Manifest.lock resolves other pods exited $status, expected 1: $(cat "$dir/out")"
grep -F "resolves other pods than the committed Podfile.lock" "$dir/out" > /dev/null || fail "no Manifest.lock resolution message: $(cat "$dir/out")"
grep -F "other (9.9)" "$dir/out" > /dev/null || fail "the difference is not printed: $(cat "$dir/out")"
ok "save fails when Pods/Manifest.lock resolves other pods than the committed lock"

fresh
STUB_LOCK_CHANGE=1 run save
[ "$status" = 1 ] || fail "a save whose build changes the lock exited $status, expected 1: $(cat "$dir/out")"
grep -F "resolves other pods than the committed one" "$dir/out" > /dev/null || fail "no lock message: $(cat "$dir/out")"
grep -F "a (1.0)" "$dir/out" > /dev/null || fail "the difference is not printed: $(cat "$dir/out")"
ok "save fails when the pinned build would resolve other pods, and prints the difference"

fresh
STUB_POD_VERSION=1.17.0 run save
[ "$status" = 0 ] || fail "a save whose lock differs only in its COCOAPODS: line exited $status: $(cat "$dir/out")"
ok "save passes when only the CocoaPods version that wrote the lock differs"

fresh
PODS_CACHE_CACHE_HIT=true run restore
[ "$status" = 0 ] || fail "a restore of a hit whose install adds nothing exited $status: $(cat "$dir/out")"
grep -F "added nothing" "$dir/out" > /dev/null || fail "restore did not say it added nothing: $(cat "$dir/out")"
ok "restore passes on a hit whose pod install adds nothing"

fresh
PODS_CACHE_CACHE_HIT=false run restore
[ "$status" = 1 ] || fail "a restore on a miss exited $status, expected 1: $(cat "$dir/out")"
grep -F "cache-hit true" "$dir/out" > /dev/null || fail "no miss message: $(cat "$dir/out")"
ok "restore fails on a miss"

fresh
PODS_CACHE_CACHE_HIT=true STUB_POD_NEW=1 run restore
[ "$status" = 1 ] || fail "a restore whose install brings a pod exited $status, expected 1: $(cat "$dir/out")"
grep -F "brought pods of its own" "$dir/out" > /dev/null || fail "no new-pod message: $(cat "$dir/out")"
ok "restore fails when the pod install brings a pod"

status=0
(cd "$dir" && bash "$here/check_pods_stage.sh" nonsense) > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "an unknown stage did not exit 2"
ok "an unknown stage is a usage error"

echo "check_pods_stage_test: all cases pass"
