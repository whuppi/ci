#!/usr/bin/env bash
# Checks that the booted simulator is on the iOS runtime asked for, with Safari of its version.
#
# The check of the ios-simulator capability: `make check-ios-simulator` runs it on
# a Mac after the capability booted a device. It finds the device, reads the
# version of the runtime the device is on, and fails unless that is the runtime
# asked for (by default the newest one the machine lists as available) and the
# device's Safari has the same major and minor number.
#
# IOS_SIMULATOR_UDID, IOS_SIMULATOR_VERSION, IOS_SIMULATOR_BUILD and IOS_SIMULATOR_RUNTIME reach it from
# the capability's own results. Left unset — on a developer's Mac — the device is
# then the only one booted, which is the one Flutter picks, and it is found by that.
#
# Env, all optional:
#   IOS_SIMULATOR_UDID      the device to ask (default: the one booted device;
#                           more than one booted, or none, fails)
#   IOS_SIMULATOR_RUNTIME   newest (default) or a version such as 18.6; a version
#                           the machine lists with a patch number (26.0.1 for 26.0)
#                           is the one asked for
#   IOS_SIMULATOR_TABLE     the table with the Safari of a runtime whose own number it is not (default runtimes.txt)
#   IOS_SIMULATOR_VERSION   the version the capability reported (its version
#                           output); when set alone, the runtime must be exactly it
#   IOS_SIMULATOR_BUILD     the build the capability reported (its build output);
#                           when set, the booted device itself is asked for its
#                           runtime's build, which must be it, and the machine is
#                           not asked for its list of runtimes: the capability
#                           asked before the boot which runtime to take, the
#                           newest included, and in the minute after a boot that
#                           list can take minutes to answer
#
# Overrides for the offline test (check_ios_simulator_test.sh); each default is what
# a Mac uses, so nothing changes when they are unset:
#   IOS_SIMULATOR_XCRUN        the program that runs simctl (default xcrun)
#   IOS_SIMULATOR_PLISTBUDDY   the program that reads a property list
#                              (default /usr/libexec/PlistBuddy)
#
# Usage: check_ios_simulator.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"

die() {
  echo "::error::ios-simulator: $*" >&2
  exit 1
}

xcrun="${IOS_SIMULATOR_XCRUN:-xcrun}"
simctl_out() { BOUNDED_SUBJECT=ios-simulator bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" "$xcrun" simctl "$@"; }
plistbuddy="${IOS_SIMULATOR_PLISTBUDDY:-/usr/libexec/PlistBuddy}"
asked="${IOS_SIMULATOR_RUNTIME:-newest}"

devices="$(simctl_out list devices booted -j)" || die "'simctl list devices booted' failed"

udid="${IOS_SIMULATOR_UDID:-}"
if [ -z "$udid" ]; then
  udids="$(jq -r '.devices[][] | .udid' <<< "$devices")"
  case "$udids" in
    "") die "wanted one booted simulator, found none: the capability boots it" ;;
    *$'\n'*) die "wanted one booted simulator, found several: $(tr '\n' ' ' <<< "$udids")" ;;
  esac
  udid="$udids"
fi

runtime_id="$(jq -r --arg u "$udid" '.devices | to_entries[] | select(any(.value[]; .udid == $u)) | .key' <<< "$devices")"
[ -n "$runtime_id" ] || die "wanted the device $udid booted, found it is not among the booted ones"
if [ -n "${IOS_SIMULATOR_BUILD:-}" ]; then
  build="$(simctl_out getenv "$udid" SIMULATOR_RUNTIME_BUILD_VERSION)" || die "'simctl getenv' for the runtime's build failed"
  [ "$build" = "$IOS_SIMULATOR_BUILD" ] || die "wanted the runtime the capability reported, build $IOS_SIMULATOR_BUILD, found the device on build $build"
  booted="${IOS_SIMULATOR_VERSION:?the capability reports a version beside a build}"
  echo "booted $booted, build $build, asked $asked"
else
  runtimes="$(simctl_out list runtimes -j)" || die "'simctl list runtimes' failed"
  booted="$(jq -r --arg id "$runtime_id" '.runtimes[] | select(.identifier == $id) | .version' <<< "$runtimes")"
  [ -n "$booted" ] || die "wanted the version of runtime $runtime_id, found the machine does not list it"
  # As install_runtime.sh takes it: the newest runtime that has this phone, since a
  # runtime can be made for one phone alone.
  phone_type="$(jq -r --arg u "$udid" '.devices[][] | select(.udid == $u) | .deviceTypeIdentifier // empty' <<< "$devices")"
  newest="$(jq -r --arg type "$phone_type" '[.runtimes[] | select(.platform == "iOS" and .isAvailable == true)
    | select($type == "" or (.supportedDeviceTypes // null) == null or any(.supportedDeviceTypes[]; .identifier == $type))
    | .version] | sort_by(split(".") | map(tonumber)) | last' <<< "$runtimes")"
  echo "booted $booted, newest listed $newest, asked $asked${IOS_SIMULATOR_VERSION:+, capability said $IOS_SIMULATOR_VERSION}"
  if [ -n "${IOS_SIMULATOR_VERSION:-}" ] && [ "$booted" != "$IOS_SIMULATOR_VERSION" ]; then
    die "wanted the runtime the capability reported, $IOS_SIMULATOR_VERSION, found the device on $booted"
  fi
  if [ "$asked" = newest ]; then
    [ "$booted" = "$newest" ] || die "wanted the newest runtime the machine lists, $newest, found the device on $booted"
  fi
fi
if [ "$asked" != newest ]; then
  case "$booted" in
    "$asked" | "$asked".*) ;;
    *) die "wanted the runtime $asked, found the device on $booted" ;;
  esac
fi

safari="$(simctl_out get_app_container "$udid" com.apple.mobilesafari)" || die "'simctl get_app_container' for Safari failed"
safari_version="$("$plistbuddy" -c 'Print :CFBundleShortVersionString' "$safari/Info.plist")" || die "wanted Safari's version in $safari/Info.plist, found none"
echo "Safari $safari_version"
# The runtime's own major and minor, or the safari column of runtimes.txt.
want="$(awk -F'\t' -v v="$booted" '$0 !~ /^#/ && NF >= 9 && ($1 "") == (v "") { print $9; exit }' "${IOS_SIMULATOR_TABLE:-$(dirname "$0")/runtimes.txt}")"
[ -n "$want" ] || want="$(cut -d. -f1,2 <<< "$booted")"
case "$safari_version" in
  "$want" | "$want".*) ;;
  *) die "wanted Safari $want for the runtime $booted, found Safari $safari_version" ;;
esac
