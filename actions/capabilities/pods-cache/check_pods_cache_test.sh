#!/usr/bin/env bash
# Proves check_pods_cache.sh offline, on a Pods folder made by hand.
#
# before: a hit with a folder whose Manifest.lock is the app's own Podfile.lock
# passes and records the folder's listing; a miss, no folder, no Manifest.lock, a
# lock of another resolution and no lock at all each fail with their own words.
# after: the same folder and an install log that says the work is done passes; a
# folder the install changed, a log that names a pod it installed, no log and no
# recorded listing each fail. A stage that does not exist fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# A resolved macOS app: the lock, and the Pods folder CocoaPods made from it.
synced() {
  rm -rf "$dir/proj" "$dir/listing" "$dir/pods-install.log"
  mkdir -p "$dir/proj/example/macos/Pods/Target Support Files/file_selector_macos" \
    "$dir/proj/example/macos/Pods/Local Podspecs"
  printf 'PODS:\n  file_selector_macos (0.9.5+2)\nCHECKOUT OPTIONS: none\n' > "$dir/proj/example/macos/Podfile.lock"
  cp "$dir/proj/example/macos/Podfile.lock" "$dir/proj/example/macos/Pods/Manifest.lock"
  : > "$dir/proj/example/macos/Pods/file_selector_macos.podspec.json"
  printf 'Pod installation complete! There is 1 dependency from the Podfile and 1 total pod installed.\n' > "$dir/pods-install.log"
}

# run <stage> [VAR=value...]: the folder, the listing and the log of the tree above.
run() {
  local stage="$1" got=0
  shift
  env PODS_CACHE_TARGET=macos PODS_CACHE_HIT=true \
    PODS_CACHE_PROJECTS="$dir/proj" PODS_CACHE_LISTING="$dir/listing" \
    PODS_CACHE_LOG="$dir/pods-install.log" "$@" \
    bash "$here/check_pods_cache.sh" "$stage" > "$dir/out" 2> "$dir/err" || got=$?
  [ "$got" = "${want:-0}" ] || { cat "$dir/err" >&2; fail "$stage: exit $got, expected ${want:-0}"; }
}

synced
run before
[ -s "$dir/listing" ] || fail "the listing was not recorded"
grep -F '5 paths restored' "$dir/out" > /dev/null || fail "no count of the restored folder: $(cat "$dir/out")"
ok "before: a hit with the app's own folder passes and records its listing"

want=1
synced
run before PODS_CACHE_HIT=false
grep -F "the restore must report cache-hit true" "$dir/err" > /dev/null || fail "a miss was not refused: $(cat "$dir/err")"

want=1 synced
rm -rf "$dir/proj/example/macos/Pods"
run before
grep -F "the restore left no Pods folder" "$dir/err" > /dev/null || fail "no folder was not refused: $(cat "$dir/err")"

want=1 synced
rm "$dir/proj/example/macos/Pods/Manifest.lock"
run before
grep -F "holds no Manifest.lock" "$dir/err" > /dev/null || fail "no Manifest.lock was not refused: $(cat "$dir/err")"

want=0
synced
printf '\nSPEC CHECKSUMS:\n  file_selector_macos: aaaa\n\nCOCOAPODS: 1.16.2\n' >> "$dir/proj/example/macos/Podfile.lock"
printf 'PODS:\n  file_selector_macos (0.9.5+2)\nCHECKOUT OPTIONS: none\n\nSPEC CHECKSUMS:\n  file_selector_macos: bbbb\n\nCOCOAPODS: 1.17.0\n' > "$dir/proj/example/macos/Pods/Manifest.lock"
run before
ok "before: an archive from another machine, the same pods with its own spec checksums and CocoaPods version, passes"
want=1

want=1 synced
printf 'PODS:\n  other_pod (9.9)\n' > "$dir/proj/example/macos/Pods/Manifest.lock"
run before
grep -F "the archive came from another resolution" "$dir/err" > /dev/null || fail "another resolution was not refused: $(cat "$dir/err")"

want=1 synced
rm "$dir/proj/example/macos/Podfile.lock"
run before
grep -F "no Podfile.lock to compare" "$dir/err" > /dev/null || fail "a bare app was not refused: $(cat "$dir/err")"
want=0
ok "before: a miss, no folder, no Manifest.lock, another resolution and no lock each fail, each with its own words"

synced
run before
run after
grep -F "worked in the restored folder and added nothing" "$dir/out" > /dev/null || fail "a quiet install was refused: $(cat "$dir/out") $dir/err"
ok "after: the folder the install left is the folder that was restored"

synced
run before
mkdir -p "$dir/proj/example/macos/Pods/new_pod"
want=1
run after
grep -F "the install changed the restored folder" "$dir/err" > /dev/null || fail "a folder that gained a pod passed: $(cat "$dir/err")"
want=0

synced
run before
rm "$dir/proj/example/macos/Pods/file_selector_macos.podspec.json"
want=1
run after
grep -F "the install changed the restored folder" "$dir/err" > /dev/null || fail "a folder that lost a path passed: $(cat "$dir/err")"
want=0

synced
run before
printf 'Installing file_selector_macos (0.9.5+2)\nPod installation complete!\n' > "$dir/pods-install.log"
want=1
run after
grep -F "the install brought pods of its own" "$dir/err" > /dev/null || fail "an install that fetched pods passed: $(cat "$dir/err")"
want=0

synced
run before
rm "$dir/pods-install.log"
want=1
run after
grep -F "no install log at" "$dir/err" > /dev/null || fail "a missing log was not refused: $(cat "$dir/err")"
want=0

synced
want=1
run after
grep -F "no listing was recorded by the before phase" "$dir/err" > /dev/null || fail "an unrecorded listing was not refused: $(cat "$dir/err")"
want=0
ok "after: a changed folder, an install that brought pods, no log and no recorded listing each fail"

synced
want=1
run before PODS_CACHE_TARGET=ios
grep -F "the restore left no Pods folder at example/ios/Pods" "$dir/err" > /dev/null || fail "the other target's bare folder was not refused: $(cat "$dir/err")"
want=1
run sideways
grep -F "unknown stage" "$dir/err" > /dev/null || fail "an unknown stage was not refused: $(cat "$dir/err")"
want=0
ok "a target with no folder of its own and a stage that does not exist are both refused"

echo "check_pods_cache_test: all cases pass"
