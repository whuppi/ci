#!/usr/bin/env bash
# Checks one phase of the CocoaPods cache's round trip: the folder the archive
# brought back, and what the pod install a macOS or iOS build does made of it.
#
#   before  after the restore, before any install: the restore answered a hit, the
#           Pods folder is there, it holds Manifest.lock, and that file is the
#           app's own Podfile.lock byte for byte — the folder belongs to this
#           project and this resolution, not to another one under the same key.
#           The folder's listing is recorded for the second phase.
#   after   after the install a build runs: the listing is the same as the one
#           recorded, and the install's log names no pod it installed. So the
#           restored folder was the folder it worked in, and nothing was fetched
#           or rebuilt into it.
# It fails with `::error::pods-cache: <what was wanted and what was found>`.
#
# Inputs by environment:
#   PODS_CACHE_TARGET  ios or macos (required: the two are different projects)
#   PODS_CACHE_STAGE   before or after, instead of the argument (`make
#                      check-pods-cache` passes no argument)
#   PODS_CACHE_HIT     the capability's cache-hit result
#   PODS_CACHE_LOG     the install's log, for the after phase (default
#                      $RUNNER_TEMP/pods-install.log)
#
# Overrides for the offline test (check_pods_cache_test.sh); each default is what
# a runner uses, so nothing changes when they are unset:
#   PODS_CACHE_PROJECTS  the folder that holds example/ (default GITHUB_WORKSPACE,
#                        else the current folder)
#   PODS_CACHE_LISTING   the file the listing is recorded in (default
#                        $RUNNER_TEMP/pods-listing.txt)
#
# Usage: PODS_CACHE_TARGET=macos check_pods_cache.sh [before|after]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

die() {
  echo "::error::pods-cache: $*" >&2
  exit 1
}

target="${PODS_CACHE_TARGET:-}"
case "$target" in
  ios | macos) ;;
  *) die "PODS_CACHE_TARGET is '$target', the targets are ios and macos" ;;
esac

root="${PODS_CACHE_PROJECTS:-${GITHUB_WORKSPACE:-$(pwd)}}"
app="$root/example/$target"
pods="$app/Pods"
listing="${PODS_CACHE_LISTING:-${RUNNER_TEMP:-/tmp}/pods-listing.txt}"

# The folder's paths, sorted and relative into [out], so a file added, dropped or
# moved by an install is a line that moves.
record() {
  (cd "$pods" && find . ! -name . | LC_ALL=C sort) > "$1"
}

# The phase is the argument, or the stage of the run: `make check-pods-cache` names
# no argument, and the round trip's steps set PODS_CACHE_STAGE.
stage="${1:-${PODS_CACHE_STAGE:-before}}"
case "$stage" in
  before)
    [ "${PODS_CACHE_HIT:-}" = true ] || die "the restore must report cache-hit true, it reported '${PODS_CACHE_HIT:-}'"
    [ -d "$pods" ] || die "the restore left no Pods folder at example/$target/Pods"
    [ -f "$pods/Manifest.lock" ] || die "the restored folder holds no Manifest.lock, so it is not a CocoaPods folder"
    [ -f "$app/Podfile.lock" ] || die "the app has no Podfile.lock to compare the folder with"
    # The archive may come from another machine, which writes its own spec checksums and
    # CocoaPods version; the pods it resolved must be this app's (lock_resolution.sh).
    [ "$(bash "$here/lock_resolution.sh" "$pods/Manifest.lock")" = "$(bash "$here/lock_resolution.sh" "$app/Podfile.lock")" ] ||
      die "Pods/Manifest.lock does not resolve the pods of example/$target/Podfile.lock: the archive came from another resolution than this app's"
    record "$listing"
    echo "pods-cache: $(wc -l < "$listing" | tr -d ' ') paths restored before the install"
    ;;
  after)
    [ -s "$listing" ] || die "no listing was recorded by the before phase: run '$0 before' first"
    now="$listing.now"
    record "$now"
    if ! cmp -s "$listing" "$now"; then
      gone="$(comm -23 "$listing" "$now" | sed -n 1,5p)"
      added="$(comm -13 "$listing" "$now" | sed -n 1,5p)"
      die "the install changed the restored folder; gone: $(tr '\n' ' ' <<< "$gone")added: $(tr '\n' ' ' <<< "$added")"
    fi
    log="${PODS_CACHE_LOG:-${RUNNER_TEMP:-/tmp}/pods-install.log}"
    [ -f "$log" ] || die "no install log at $log: the after phase reads what pod install printed"
    grep -F "Pod installation complete" "$log" > /dev/null ||
      die "the install log never says 'Pod installation complete': $(tail -3 "$log")"
    if grep -E '^Installing ' "$log" > /dev/null; then
      die "the install brought pods of its own: $(grep -E '^Installing ' "$log" | sed -n 1,3p | tr '\n' ' ')"
    fi
    echo "pods-cache: the install worked in the restored folder and added nothing"
    ;;
  *) die "unknown stage '$stage', use before or after" ;;
esac
