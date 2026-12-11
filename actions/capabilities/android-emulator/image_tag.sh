#!/usr/bin/env bash
# Prints the system image tag the android-emulator capability uses for an API
# level: the x86_64 image `system-images;android-<level>;<tag>;x86_64`.
#
#   image_tag.sh <api-level>      prints aosp_atd, or default where no ATD image exists
#
# The rule: aosp_atd (Automated Test Device, the stripped-down CI image) wherever
# Google publishes one, so every level that has had it keeps its cache keys; the
# `default` image (AOSP, no Google apps) below that. A level with no image of
# either tag is an error that names the levels that have one. google_apis has
# no level that the two above lack, so it is never chosen.
#
# The table is levels.txt beside this file, which holds each level's tag and the
# address of Google's repository index it was read from. A level is written as
# the package path writes it (36, 37.0).
#
# Exits 2 for a missing argument and 1 for a level with no image.
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
table="$here/levels.txt"

level="${1:-}"
[ -n "$level" ] || { echo "usage: image_tag.sh <api-level>" >&2; exit 2; }

known=""
while IFS=$'\t' read -r l tag _; do
  case "$l" in '' | '#'*) continue ;; esac
  if [ "$l" = "$level" ]; then echo "$tag"; exit 0; fi
  known="$known $l"
done < "$table"
echo "::error::android-emulator: no x86_64 system image for API level $level; the levels that have one:$known" >&2
exit 1
