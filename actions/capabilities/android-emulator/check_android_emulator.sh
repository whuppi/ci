#!/usr/bin/env bash
# Checks that the Android emulator that is running is on the API level it was asked for.
#
# The check of the android-emulator capability: `make check-android-emulator` runs
# it while the emulator is alive, as the script of the capability's action does.
# It asks the device for ro.build.version.sdk and fails unless that is the whole
# number of the level (37.0 gives 37). Self-check runs it in one row per level
# of levels.txt.
#
# Env: ANDROID_HOME, the SDK whose adb to ask. ANDROID_EMULATOR_LEVEL, the level
# the emulator was started with, which the capability writes as a result of its
# own (default: the default of that input in action.yml beside this file).
#
# Overrides for the offline test (check_android_emulator_test.sh); each default is
# what a runner uses, so nothing changes when they are unset:
#   ANDROID_EMULATOR_ACTION   the action file that holds the default level
#                             (default action.yml beside this file)
#
# Usage: ANDROID_HOME=<sdk> [ANDROID_EMULATOR_LEVEL=<level>] check_android_emulator.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/android_emulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"

die() {
  echo "::error::android-emulator: $*" >&2
  exit 1
}

sdk="${ANDROID_HOME:-}"
[ -n "$sdk" ] || die "ANDROID_HOME is not set; the runner sets it, or name an SDK yourself"
adb="$sdk/platform-tools/adb"
[ -x "$adb" ] || die "wanted adb at $adb, found none"

level="${ANDROID_EMULATOR_LEVEL:-}"
if [ -z "$level" ]; then
  action="${ANDROID_EMULATOR_ACTION:-$here/action.yml}"
  level="$(awk '/^  api-level:/ { f = 1 } f && /default:/ { gsub(/[^0-9.]/, ""); print; exit }' "$action")"
  [ -n "$level" ] || die "ANDROID_EMULATOR_LEVEL is not set and $action has no default level"
fi
case "$level" in
  [0-9]*) ;;
  *) die "the level $level is not an API level; write it as 30 or 37.0" ;;
esac
want="${level%%.*}"

found="$(BOUNDED_SUBJECT=android-emulator bounded_out "$ANDROID_EMULATOR_ADB_LIMIT" "$adb" shell getprop ro.build.version.sdk | tr -d '\r')" || die "'adb shell getprop ro.build.version.sdk' failed"
echo "sdk level $found"
[ -n "$found" ] || die "wanted API level $want, found no answer from the device"
[ "$found" = "$want" ] || die "wanted API level $want (asked for $level), found $found"
