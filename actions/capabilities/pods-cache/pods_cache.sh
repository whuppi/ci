#!/usr/bin/env bash
# The CocoaPods cache's two shell steps: the project it may archive, and the answer
# of the restore that ran.
#
#   pods_cache.sh check  the target is one this capability knows, and the app of
#                        that target has a Podfile.lock. The lock IS the cache key,
#                        so a project with none is refused here rather than archived
#                        under the empty hash every other lockless project shares.
#   pods_cache.sh hit    the answer of the cache step that ran, written as the
#                        result cache-hit: PODS_CACHE_HIT for the row's make target,
#                        which is what check_pods_cache.sh asserts. Nothing is
#                        written when no cache step answered.
#
# Inputs by environment, from action.yml: INPUTS_TARGET, INPUTS_CACHE_HIT.
#
# Overrides for the offline test (pods_cache_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   PODS_CACHE_PROJECTS  the folder that holds example/ (default GITHUB_WORKSPACE,
#                        else the current folder)
#
# Usage: INPUTS_TARGET=macos pods_cache.sh check|hit
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

die() {
  echo "::error::pods-cache: $*" >&2
  exit 1
}

target="${INPUTS_TARGET:-}"
case "$target" in
  ios | macos) ;;
  *) die "INPUTS_TARGET is '$target', the targets are ios and macos" ;;
esac

root="${PODS_CACHE_PROJECTS:-${GITHUB_WORKSPACE:-$(pwd)}}"

case "${1:-}" in
  check)
    lock="$root/example/$target/Podfile.lock"
    [ -f "$lock" ] || die "no Podfile.lock at example/$target: the pods of this app have never been resolved, so there is nothing to cache and no key to name. Run the build once (flutter build $target), commit example/$target/Podfile.lock, or take pods-cache off this row."
    echo "pods-cache: example/$target/Podfile.lock is there; the archive is keyed on it"
    ;;
  hit)
    [ -n "${INPUTS_CACHE_HIT:-}" ] || exit 0  # passes: no cache step ran, so there is no hit to report
    write_result cache-hit "$INPUTS_CACHE_HIT"
    ;;
  *)
    echo "usage: pods_cache.sh check|hit" >&2
    exit 2
    ;;
esac
