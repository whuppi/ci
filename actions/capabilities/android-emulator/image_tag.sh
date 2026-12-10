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
# The table is Google's own repository index, the x86_64 `remotePackage` paths
# of each file. A level is written as the package path writes it (36, 37.0).
#   aosp_atd   https://dl.google.com/android/repository/sys-img/aosp_atd/sys-img2-3.xml
#              (listed by https://dl.google.com/android/repository/addons_list-5.xml)
#              levels 30 and up; none below 30
#   default    https://dl.google.com/android/repository/sys-img/android/sys-img2-3.xml
#              levels 21 and up, every one; 37.0 is the newest of both files
#   google_apis https://dl.google.com/android/repository/sys-img/google_apis/sys-img2-3.xml
#              levels 21 to 26 and 28 and up: checked, adds nothing to the two above
# Update the table from those files when Google publishes a level.
#
# Exits 2 for a missing argument and 1 for a level with no image.
set -eo pipefail

atd_levels="30 31 32 33 34 35 36 37.0"
default_levels="21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37.0"

level="${1:-}"
[ -n "$level" ] || { echo "usage: image_tag.sh <api-level>" >&2; exit 2; }

case " $atd_levels " in
  *" $level "*) echo aosp_atd; exit 0 ;;
esac
case " $default_levels " in
  *" $level "*) echo default; exit 0 ;;
esac
echo "::error::android-emulator: no x86_64 system image for API level $level; the levels that have one: $default_levels" >&2
exit 1
