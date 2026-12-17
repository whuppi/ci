#!/usr/bin/env bash
# One stage of the CocoaPods cache round trip of the rows of this repository's checks,
# run by `make check-pods-cache` on the machine the row gave it. The committed app is
# example/macos (actions/row/fixtures/row-package/example).
#
# save: the build of the committed app writes the Pods folder the save step archives after
#       this target. The folder's Manifest.lock must exist and resolve the pods of the committed
#       Podfile.lock, and the lock the build wrote must be the committed one: a pinned Flutter
#       that would write another lock fails here, before any archive is made.
# restore: the setup restored the archive on a machine of its own. The restored folder must be
#       the hit that matches the app's lock (check_pods_cache.sh before), and a pod install in it
#       must bring nothing new (check_pods_cache.sh after).
#
# The row's env file gives PODS_CACHE_CACHE_HIT (the setup's cache-hit result).
#
# Usage: check_pods_stage.sh save|restore
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

die() {
  echo "::error::pods-cache: $*" >&2
  exit 1
}

# The restore's answer, under the name the check reads it by; the capability writes it
# as PODS_CACHE_CACHE_HIT.
export PODS_CACHE_TARGET=macos PODS_CACHE_HIT="${PODS_CACHE_CACHE_HIT:-}"
export PODS_CACHE_PROJECTS="$root" PODS_CACHE_LISTING="$work/listing.txt"
lock="$root/example/macos/Podfile.lock"

case "${1:-}" in
  save)
    [ -f "$lock" ] || die "no committed Podfile.lock at example/macos"
    cp "$lock" "$work/committed.lock"
    bash "$here/../../../tool/ci/pods_example.sh" build "$work/build.log"
    # The resolution must match (lock_resolution.sh says what that is and what it leaves out).
    bash "$here/lock_resolution.sh" "$work/committed.lock" > "$work/committed.resolution"
    bash "$here/lock_resolution.sh" "$lock" > "$work/built.resolution"
    if ! cmp -s "$work/committed.resolution" "$work/built.resolution"; then
      diff "$work/committed.resolution" "$work/built.resolution" >&2 || true
      die "the build wrote a Podfile.lock that resolves other pods than the committed one: the pinned Flutter resolves the pods of example/macos differently (the difference is above)"
    fi
    manifest="$root/example/macos/Pods/Manifest.lock"
    [ -f "$manifest" ] || die "the build left no Pods/Manifest.lock at example/macos: the save step has nothing to archive"
    bash "$here/lock_resolution.sh" "$manifest" > "$work/manifest.resolution"
    if ! cmp -s "$work/committed.resolution" "$work/manifest.resolution"; then
      diff "$work/committed.resolution" "$work/manifest.resolution" >&2 || true
      die "Pods/Manifest.lock resolves other pods than the committed Podfile.lock: the build left a folder of another resolution (the difference is above)"
    fi
    echo "pods-cache: the build wrote the committed Podfile.lock; the Pods folder is ready to save"
    ;;
  restore)
    bash "$here/check_pods_cache.sh" before
    bash "$here/../../../tool/ci/pods_example.sh" build "$work/build.log"
    (cd "$root/example/macos" && pod install) 2>&1 | tee "$work/pod-install.log"
    PODS_CACHE_LOG="$work/pod-install.log" bash "$here/check_pods_cache.sh" after
    ;;
  *)
    echo "usage: check_pods_stage.sh save|restore" >&2
    exit 2
    ;;
esac
