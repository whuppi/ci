#!/usr/bin/env bash
# Prints the system image tag the android-emulator capability uses for an API
# level, and writes the level and the tag as the capability's results:
# ANDROID_EMULATOR_LEVEL and ANDROID_EMULATOR_TAG.
#
#   image_tag.sh <api-level>          prints aosp_atd, or default where no ATD image exists
#   image_tag.sh <api-level> <tag>    prints <tag> when the level has that image
#
# The rule: aosp_atd (Automated Test Device, the stripped-down CI image) wherever
# Google publishes one, so every level that has had it keeps its cache keys; the
# `default` image (AOSP, no Google apps) below that. A level with no image of
# either tag is an error that names the levels that have one. google_apis is
# never chosen by the rule: it carries Google's own apps (Chrome), and a row
# that needs them names the tag as the second argument (the row key
# android-emulator-image). An empty second argument is no argument.
#
# The tables are levels.txt (each level's own tag) and images.txt (the further
# tags a row may name) beside this file; both give the address of Google's
# repository index they were read from. A level is written as the package path
# writes it (36, 37.0).
#
# Exits 2 for a missing argument and 1 for a level with no image or a tag the
# level lacks.
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
table="$here/levels.txt"
extra="$here/images.txt"

level="${1:-}"
want="${2:-}"
[ -n "$level" ] || { echo "usage: image_tag.sh <api-level> [<tag>]" >&2; exit 2; }

# The tag on standard output (emulator.sh reads it there) and as a result of the
# capability, so the row's make target sees the level it booted and the image it
# used. Nothing is written when the caller named no RESULT_FILE.
answer() {
  write_result level "$level"
  write_result tag "$1"
  echo "$1"
}

known=""
own=""
while IFS=$'\t' read -r l tag _; do
  case "$l" in '' | '#'*) continue ;; esac
  if [ "$l" = "$level" ]; then own="$tag"; fi
  known="$known $l"
done < "$table"
if [ -z "$own" ]; then
  echo "::error::android-emulator: no x86_64 system image for API level $level; the levels that have one:$known" >&2
  exit 1
fi
if [ -z "$want" ] || [ "$want" = "$own" ]; then answer "$own"; exit 0; fi  # passes: the level's own image is the one asked for

tags="$own"
while IFS=$'\t' read -r l tag _; do
  case "$l" in '' | '#'*) continue ;; esac
  if [ "$l" = "$level" ]; then
    if [ "$tag" = "$want" ]; then answer "$tag"; exit 0; fi  # passes: the level has the image asked for
    tags="$tags $tag"
  fi
done < "$extra"
echo "::error::android-emulator: no x86_64 system image tagged $want for API level $level; the tags that level has: $tags" >&2
exit 1
