#!/usr/bin/env bash
# Prints the parts of runtimes.txt that a runner image has lines in.
#
# The rows of tool/support.yaml boot one part of the table on one fresh Mac (the
# model's `part` factor, `make check-ios-parts PART=<n>` running boot_runtimes.sh
# with INPUTS_PART), so this list is what those rows must cover:
# actions/capabilities/ios-simulator/parts_rows_test.sh fails when they part ways.
# The parts of the lines whose runner is INPUTS_IMAGE (macos-15 or macos-26) are
# printed once each, in rising order, as a JSON array of numbers such as
# [1,2,3], to standard output and, as `parts=[1,2,3]`, to RESULT_FILE through
# write_result of tool/ci/capability_lib.sh. An image with no line prints [].
#
# Override for the offline test (list_parts_test.sh):
#   IOS_SIMULATOR_TABLE   the table to read (default runtimes.txt)
#
# Usage: INPUTS_IMAGE=macos-15 RESULT_FILE="$GITHUB_OUTPUT" list_parts.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

table="${IOS_SIMULATOR_TABLE:-$here/runtimes.txt}"
image="${INPUTS_IMAGE:-}"

case "$image" in
  macos-15 | macos-26) ;;
  *)
    echo "::error::ios-simulator: INPUTS_IMAGE is '$image', expected macos-15 or macos-26" >&2
    exit 1
    ;;
esac

parts="$(awk -F'\t' -v image="$image" '
  $0 !~ /^#/ && NF >= 6 && $3 == image { seen[$6 + 0] = 1 }
  END {
    n = 0
    for (p in seen) list[++n] = p + 0
    for (i = 2; i <= n; i++) {
      v = list[i]
      for (j = i - 1; j >= 1 && list[j] > v; j--) list[j + 1] = list[j]
      list[j + 1] = v
    }
    out = "["
    for (i = 1; i <= n; i++) out = out (i > 1 ? "," : "") list[i]
    print out "]"
  }' "$table")"

echo "$parts"
write_result parts "$parts"
