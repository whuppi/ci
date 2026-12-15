#!/usr/bin/env bash
# Prints what a CocoaPods lock (Podfile.lock or Pods/Manifest.lock) resolves: its pods
# and their versions, dependencies, sources and the Podfile's checksum. It leaves out
# the two parts the machine that ran `pod` writes rather than the resolution: the
# `SPEC CHECKSUMS` section (CocoaPods computes each from its own JSON rendering of a
# podspec, which differs between Ruby and JSON versions for the same pod; CocoaPods
# issues 8931 and 12807) and the `COCOAPODS:` line (the version of the tool itself).
# Two locks resolve the same pods exactly when this prints the same text for both.
#
# Usage: lock_resolution.sh <lock file>
# Tests: actions/capabilities/pods-cache/lock_resolution_test.sh
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: $0 <lock file>" >&2; exit 2; }
[ -f "$1" ] || { echo "lock_resolution: no lock at $1" >&2; exit 2; }

# A section starts with a line at the left margin ending in a colon and runs to the
# next blank line.
awk '
  /^SPEC CHECKSUMS:/ { skip = 1; next }
  skip && /^$/       { skip = 0; next }
  skip               { next }
  /^COCOAPODS:/      { next }
                     { print }
' "$1"
