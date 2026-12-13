#!/usr/bin/env bash
# Walks the iOS runtimes of one pile on one Mac, one after the other.
#
# A scarce runner walks its table in piles: the row of a pile hands the pile's
# versions to this script through the factor's own argument, as one
# comma-joined word (`RUNTIMES=15.2,15.4,15.5`), and this script boots them on
# this one Mac in that order. Everything a walk does that is not iOS — the log
# group per version, the time limit per version, going on after a failure, the
# error line that names the version, the table of results and the exit
# status — belongs to walk_values of tool/ci/capability_lib.sh. What is iOS is
# the two functions below: install one runtime, boot its device and prove it;
# and take it away again.
#
# For every version of the list, in the order it came:
#
#   1. notes whether `xcrun simctl list runtimes` already lists the version
#   2. runs install_runtime.sh for it with the model of its line in
#      runtimes.txt (the table beside this script), the script the
#      ios-simulator action runs
#   3. boots the device and polls the machine until it lists the device as
#      Booted, then fails the version unless the device's runtime version begins
#      with the version and Safari's CFBundleShortVersionString, read from the
#      runtime's own files (`runtimeRoot` in `simctl list runtimes -j`), begins
#      with the same major and minor
#   4. shuts the device down and deletes it
#   5. removes the runtime again when this walk fetched it:
#        download  `xcrun simctl runtime delete <id>`, the id being the key of
#                  the version in `xcrun simctl runtime list -j`. On iOS 18.0
#                  and later that delete answers "Removed the runtime, but did
#                  not reclaim its MobileAsset: <path>" and leaves the runtime's
#                  asset about 8 GB under
#                  /System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime;
#                  the removal below reads that path from the answer and deletes
#                  the `.asset` folder it lies in, as root. Apple's own note
#                  says the folder is removed only when System Integrity
#                  Protection is off, and GitHub's hosted images run with it
#                  off; a machine that says otherwise is refused by name, and a
#                  path outside that folder is refused before anything is
#                  deleted.
#        package   the folder "iOS <version>.simruntime" under
#                  /Library/Developer/CoreSimulator/Profiles/Runtimes, removed
#                  as root
#   6. prints the free disk
#
# What a version proves is that the runtime installs, a device of it reaches
# Booted, and Safari is that version. The walk does not wait for the first-boot
# data migration (com.apple.-0LaunchServicesMigrator): on GitHub's Macs it took
# 90 to 230 seconds per version and over five minutes on iOS 18 (about half of
# each version's time, run of PR 118), and a device can shut itself down after
# it (iOS 17.5 there; actions/runner-images#15334). None of the three proofs
# needs the migration to finish, so `simctl boot` starts the device and the
# walk polls `simctl list devices -j` until its state is Booted.
#
# A version that is not a line of the table is refused before anything runs:
# the table is the one list of what the capability accepts.
#
# Inputs, by environment: RUNTIMES (the pile's versions, comma-joined, as the
# row passes the factor's argument).
#
# Overrides for the offline test (boot_runtimes_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   IOS_SIMULATOR_TABLE          the table to read (default runtimes.txt)
#   IOS_SIMULATOR_INSTALL        the install script (default install_runtime.sh)
#   IOS_SIMULATOR_AS_ROOT        the command that removes a file as root; set
#                                and empty runs it as the caller (default sudo)
#   IOS_SIMULATOR_RUNTIMES_DIR   folder of package runtimes (default
#                                /Library/Developer/CoreSimulator/Profiles/Runtimes)
#   IOS_SIMULATOR_ASSET_ROOT     folder Apple keeps an unreclaimed runtime
#                                asset in (default
#                                /System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime)
#   IOS_SIMULATOR_PLISTBUDDY     the plist reader (default /usr/libexec/PlistBuddy)
#   IOS_SIMULATOR_TMP            folder of the work folder (default RUNNER_TEMP,
#                                else TMPDIR, else /tmp)
#   IOS_SIMULATOR_LIMIT          seconds a short command may run (default 120)
#   IOS_SIMULATOR_VERSION_LIMIT  seconds one version may run (default 1500)
#
# Usage: RUNTIMES=15.2,15.4,15.5 boot_runtimes.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

table="${IOS_SIMULATOR_TABLE:-$here/runtimes.txt}"
install_script="${IOS_SIMULATOR_INSTALL:-$here/install_runtime.sh}"
as_root="$(as_root IOS_SIMULATOR)"
runtimes_dir="${IOS_SIMULATOR_RUNTIMES_DIR:-/Library/Developer/CoreSimulator/Profiles/Runtimes}"
plistbuddy="${IOS_SIMULATOR_PLISTBUDDY:-/usr/libexec/PlistBuddy}"
tmp_dir="${IOS_SIMULATOR_TMP:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}"
short_limit="${IOS_SIMULATOR_LIMIT:-120}"
version_limit="${IOS_SIMULATOR_VERSION_LIMIT:-1500}"
asset_root="${IOS_SIMULATOR_ASSET_ROOT:-/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime}"

list="${RUNTIMES:-}"
if [ -z "$list" ]; then
  echo "::error::ios-simulator: RUNTIMES names no version to walk; a row that piles passes RUNTIMES=<version>,<version>,…" >&2
  exit 1
fi

# The line of one version in the table: how it is fetched, and the model its
# device is made from. Empty when the table holds no such line.
line_of() {
  awk -F'\t' -v v="$1" '$0 !~ /^#/ && NF >= 5 && ($1 "") == (v "") { print $2 "\t" $5; exit }' "$table"
}

# The list must be lines of the table: the table is the one list of what the
# capability accepts, and a row built from a stale copy of it says so here.
accepted="$(awk -F'\t' '$0 !~ /^#/ && NF { printf "%s ", $1 }' "$table")"
entries="$(tr ',' '\n' <<< "$list")"
while IFS= read -r entry; do
  [ -n "$entry" ] || continue
  version="${entry%%:*}"
  case " $accepted " in
    *" $version "*) ;;
    *)
      echo "::error::ios-simulator: $version is not a line of $(basename "$table"); the capability accepts:$accepted" >&2
      exit 1
      ;;
  esac
done <<< "$entries"

work="$(mktemp -d "$tmp_dir/ios-walk.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT

# listed <version>: succeeds when the machine lists an available iOS runtime of
# that version (a listed 26.0.1 answers 26.0).
listed() {
  local json
  json="$(bounded "$short_limit" xcrun simctl list runtimes -j)" ||
    { echo "::error::ios-simulator: xcrun simctl list runtimes -j failed" >&2; return 1; }
  jq -e --arg want "$1" '[.runtimes[] | select(.platform == "iOS" and .isAvailable == true)
    | select(.version == $want or (.version | startswith($want + ".")))] | length > 0' <<< "$json" >/dev/null
}

# device_state <udid>: the state the machine lists for the device, or "missing".
device_state() {
  xcrun simctl list devices -j | jq -r --arg u "$1" '[.devices[][] | select(.udid == $u) | .state] | first // "missing"'
}

# wait_booted <udid>: returns once the machine lists the device as Booted.
wait_booted() {
  until [ "$(device_state "$1")" = Booted ]; do
    sleep 1
  done
}

# boot_device <version> <udid>: boots the device and waits for it to list as
# Booted, within short_limit. A boot of a device that is already booted is no
# error: the wait decides. The wait does not include the first-boot data
# migration (see the header).
boot_device() {
  bounded "$short_limit" xcrun simctl boot "$2" > /dev/null 2>&1 || true
  bounded "$short_limit" wait_booted "$2" ||
    { echo "::error::ios-simulator: $1: the device did not reach Booted in $short_limit seconds" >&2; return 1; }
}

# install_and_prove <version>: fetches the runtime the machine lacks, boots the
# device of the table's model for it, and proves the runtime and Safari are the
# version asked for. Runs under walk_values' time limit, so it speaks by its
# exit status. RUNNER_TEMP is this walk's work folder, not the runner's: the
# install's results belong to one version, and the row's env file must not end
# up naming a device this script has already shut down and deleted.
install_and_prove() {
  local v="$1" how model line udid runtimes id booted mm root sv res
  line="$(line_of "$v")"
  how="${line%%$'\t'*}"
  model="${line#*$'\t'}"
  res="$work/result-$v"
  : > "$res"
  if listed "$v"; then
    echo "iOS $v: already listed by the machine"
    echo listed > "$work/got-$v"
  else
    echo "iOS $v: not listed, the install fetches it ($how)"
    echo "$how" > "$work/got-$v"
  fi
  INPUTS_RUNTIME="$v" INPUTS_MODEL="$model" RESULT_FILE="$res" RUNNER_TEMP="$work" bash "$install_script" || return 1
  udid="$(sed -n 's/^udid=//p' "$res")"
  [ -n "$udid" ] || { echo "::error::ios-simulator: $v: the install named no device" >&2; return 1; }
  echo "$udid" > "$work/udid-$v"
  boot_device "$v" "$udid" || return 1
  runtimes="$(xcrun simctl list runtimes -j)"
  id="$(xcrun simctl list devices -j | jq -r --arg u "$udid" '.devices | to_entries[] | select(any(.value[]; .udid == $u)) | .key')"
  booted="$(jq -r --arg id "$id" '.runtimes[] | select(.identifier == $id) | .version' <<< "$runtimes")"
  echo "booted runtime $booted"
  case "$booted" in
    "$v" | "$v".*) ;;
    *)
      echo "::error::ios-simulator: the booted runtime '$booted' does not begin with $v" >&2
      return 1
      ;;
  esac
  mm="$(cut -d. -f1,2 <<< "$v")"
  root="$(jq -r --arg id "$id" '.runtimes[] | select(.identifier == $id) | .runtimeRoot' <<< "$runtimes")"
  [ -n "$root" ] && [ "$root" != null ] ||
    { echo "::error::ios-simulator: $v: the machine gives no runtimeRoot for $id" >&2; return 1; }
  sv="$("$plistbuddy" -c 'Print :CFBundleShortVersionString' "$root/Applications/MobileSafari.app/Info.plist")"
  echo "Safari $sv"
  case "$sv" in
    "$mm" | "$mm".*) ;;
    *)
      echo "::error::ios-simulator: Safari '$sv' does not begin with $mm" >&2
      return 1
      ;;
  esac
}

# reclaim_asset <version> <path>: deletes the runtime asset Apple's delete
# could not reclaim. The path is an AssetData folder inside a `<hash>.asset`
# folder directly under $asset_root; another path is refused by name. The write
# needs root and runs only when System Integrity Protection says it is off,
# which GitHub's hosted images do and no one's word stands for here: the
# machine is asked.
reclaim_asset() {
  local v="$1" path="$2" asset rest sip ok=1
  path="${path%/}"
  asset="${path%/*}"
  case "$asset" in
    "$asset_root"/*) rest="${asset#"$asset_root"/}" ;;
    *) rest="$asset" ;;
  esac
  case "$rest" in
    *.asset) ;;
    *) ok=0 ;;
  esac
  case "$rest" in
    */* | '' | *[!A-Za-z0-9._-]*) ok=0 ;;
  esac
  if [ "$ok" != 1 ]; then
    echo "::error::ios-simulator: $v: the asset path '$path' is not one folder named <hash>.asset under $asset_root; nothing was removed" >&2
    return 1
  fi
  sip="$(csrutil status 2>/dev/null || true)"
  case "$sip" in
    *"System Integrity Protection status: disabled"*) ;;
    *)
      echo "::error::ios-simulator: $v: '$asset' can only be removed with System Integrity Protection off and this machine says: $sip" >&2
      return 1
      ;;
  esac
  echo "removing the asset Apple left: $asset"
  bounded "$short_limit" $as_root rm -rf "${asset:?reclaim_asset: no asset folder to remove}"
}

# remove_one <version> <install status>: shuts the device down and deletes it,
# and takes away a runtime this walk fetched. Runs whatever the install made
# of the version, so a failure leaves no device and no runtime behind.
remove_one() {
  local v="$1" got udid ids listing id deleted left bad=0
  got="$(cat "$work/got-$v" 2>/dev/null || echo download)"
  udid="$(cat "$work/udid-$v" 2>/dev/null || true)"
  if [ -n "$udid" ]; then
    bounded "$short_limit" xcrun simctl shutdown "$udid" || true
    bounded "$short_limit" xcrun simctl delete "$udid" ||
      { echo "::error::ios-simulator: $v: the device was not deleted" >&2; bad=1; }
  fi
  if [ "$got" != listed ]; then
    case "$got" in
      package)
        # $as_root is a command prefix, empty or a word list, never quoted.
        bounded "$short_limit" $as_root rm -rf "$runtimes_dir/iOS $v.simruntime" ||
          { echo "::error::ios-simulator: $v: the runtime was not removed" >&2; bad=1; }
        ;;
      *)
        listing="$(bounded "$short_limit" xcrun simctl runtime list -j)" ||
          { echo "::error::ios-simulator: $v: the disk images were not listed" >&2; return 1; }
        ids="$(jq -r --arg want "$v" 'to_entries[] | select(.value.version == $want) | .key' <<< "$listing")"
        [ -n "$ids" ] ||
          { echo "::error::ios-simulator: $v: no disk image of it in 'xcrun simctl runtime list'" >&2; return 1; }
        for id in $ids; do
          deleted="$(bounded "$short_limit" xcrun simctl runtime delete "$id" 2>&1)" ||
            { echo "::error::ios-simulator: $v: the runtime was not removed" >&2; bad=1; continue; }
          printf '%s\n' "$deleted"
          left="$(sed -n 's/.*did not reclaim its MobileAsset: //p' <<< "$deleted" | sed -n 1p)"
          if [ -n "$left" ]; then
            reclaim_asset "$v" "$left" || bad=1
          fi
        done
        [ "$bad" = 0 ] && echo "iOS $v: runtime removed"
        ;;
    esac
  fi
  df -h /
  bounded "$short_limit" xcrun simctl runtime list || true
  [ "$bad" = 0 ]
}

BOUNDED_SUBJECT=ios-simulator
WALK_SUBJECT=iOS
WALK_TITLE="iOS runtimes booted on one Mac"
WALK_VALUE_LIMIT="$version_limit"
export BOUNDED_SUBJECT WALK_SUBJECT WALK_TITLE WALK_VALUE_LIMIT
walk_values "$list" install_and_prove remove_one
