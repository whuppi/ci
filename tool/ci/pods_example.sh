#!/usr/bin/env bash
# Builds the macOS example app of the self-check's CocoaPods jobs; when the build fails, prints CocoaPods' own error, which Flutter's build hides.
#
# Usage: pods_example.sh install <log>  the save job: the build's output goes to <log> and to the job log
#        pods_example.sh wiped          the restore job: the build's output is discarded, then the Pods folder is removed
set -euo pipefail

usage() {
  echo "usage: pods_example.sh install <log> | pods_example.sh wiped" >&2
  exit 2
}

setup() {
  fvm flutter config --no-enable-swift-package-manager
  fvm flutter create --platforms=macos --project-name selfcheck_pods example
  fvm flutter pub add --directory example file_selector_macos:0.9.5+2
}

# Flutter's build prints none of CocoaPods' lines, so a failed build runs
# pod install again, verbosely, and prints its output. Its exit status is shown
# and never used: the check fails either way.
explain_failure() {  # <step>
  local step="$1" pod_status=0
  echo "::group::$step: pod install --verbose"
  (cd example/macos && pod install --verbose) 2>&1 || pod_status=$?
  echo "pod install --verbose exited $pod_status"
  echo "::endgroup::"
  echo "::error::$step: the macOS build failed; CocoaPods' own error is in the group '$step: pod install --verbose'"
  exit 1
}

case "${1:-}" in
  install)
    [ $# -eq 2 ] || usage
    setup
    if ! (cd example && fvm flutter build macos --config-only) 2>&1 | tee "$2"; then
      explain_failure install
    fi
    ;;
  wiped)
    [ $# -eq 1 ] || usage
    setup
    if ! (cd example && fvm flutter build macos --config-only) > /dev/null; then
      explain_failure wiped
    fi
    rm -rf "${GITHUB_WORKSPACE:?}/example/macos/Pods"
    ;;
  *)
    usage
    ;;
esac
