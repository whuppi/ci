#!/usr/bin/env bash
# Reads the brake once more before a virtual machine boots (tool/ci/brake.sh,
# docs/BRAKE.md). A run is decided by its plan, and a job of it may wait hours,
# for an approval among other things; a brake pulled in between must still stop
# the machine. Passes only when the brake says on.
#
# Input by environment: BRAKE_REPO (owner/name or `none`, default whuppi/ci) and
# BRAKE_TOKEN (may be empty), as tool/ci/brake.sh reads them.
#
# Usage: check_brake.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
answer="$(bash "$here/../../../tool/ci/brake.sh")"
state="$(sed -n 's/^state=//p' <<< "$answer")"
commit="$(sed -n 's/^commit=//p' <<< "$answer")"
reason="$(sed -n 's/^reason=//p' <<< "$answer")"
repo="${BRAKE_REPO:-whuppi/ci}"

case "$state" in
  on) echo "macos-vm: the brake of $repo says on" ;;
  off)
    echo "::error::macos-vm: the brake was pulled after this run was planned; re-run all jobs (the brake of $repo at ${commit:0:7}: $reason)" >&2
    exit 1 ;;
  *)
    echo "::error::macos-vm: the brake of $repo could not be read, so no machine boots; re-run all jobs ($reason)" >&2
    exit 1 ;;
esac
