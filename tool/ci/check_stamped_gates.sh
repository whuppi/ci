#!/usr/bin/env bash
# Fails a consumer whose stamped gate files drifted from the whuppi/ci canonical.
#
# A stamped gate is a COPY: it is edited only at the canonical in whuppi/ci and
# re-stamped. This compares each file named by the canonical manifest against
# the package's own copy, from the checkout named by STAMPED_CI_DIR. A consumer
# that lacks a gate entirely is left alone, and a checkout with no manifest
# skips the check.
#
# Env: STAMPED_CI_DIR  the checkout of whuppi/ci (default .whuppi-ci)
#      STAMPED_MANIFEST  the manifest file
#                         (default <STAMPED_CI_DIR>/tool/stamped-files.txt)
# A drift prints an ::error line per file; the exit is 1 when any drifted.
#
# Usage: STAMPED_CI_DIR=.whuppi-ci check_stamped_gates.sh
set -euo pipefail

ci_dir="${STAMPED_CI_DIR:-.whuppi-ci}"
manifest="${STAMPED_MANIFEST:-$ci_dir/tool/stamped-files.txt}"
if [ ! -f "$manifest" ]; then
  echo "no stamped-files manifest — skipping"
  exit 0
fi

rc=0
while IFS= read -r f; do
  case "$f" in '' | '#'*) continue ;; esac
  [ -f "tool/$f" ] || continue   # a consumer may not carry every gate
  if ! diff -q "$ci_dir/tool/$f" "tool/$f" > /dev/null 2>&1; then
    echo "::error file=tool/$f::tool/$f drifted from whuppi/ci — do not edit a stamped copy; edit the canonical + re-stamp"
    rc=1
  fi
done < "$manifest"
[ "$rc" -eq 0 ] && echo "✓ stamped gates match whuppi/ci"
exit "$rc"
