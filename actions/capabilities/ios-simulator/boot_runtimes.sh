#!/usr/bin/env bash
# Runs the iOS runtimes of one walk on one Mac, one after the other.
#
# A scarce runner walks its table in walks: the row of a walk hands the walk's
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
#   2. chooses its Xcode from the image's Xcode folders (the one whose iOS
#      Simulator SDK is the lowest that covers the line's sdk), sets
#      DEVELOPER_DIR to it for the install and the boot, and runs
#      install_runtime.sh for it with the model of its line in runtimes.txt
#      (the table beside this script), the script the ios-simulator action runs
#   3. builds the shared cache of a runtime the machine already listed, boots the
#      device and waits with wait_simulator.sh until the Mac answers
#      quickly again (it also checks the daemons that install_runtime.sh wrote off
#      on an iOS 27 device), then fails the version unless the version of the
#      runtime the install made the device on begins with the version and
#      Safari's CFBundleShortVersionString begins with the same major and minor,
#      and Safari shows a page of this machine (prove_safari_page.sh).
#      `simctl list` is not asked for runtimes again: on a machine still busy with
#      the boot it can take minutes, and `bootstatus` has already said the device
#      booted
#   4. shuts the device down and deletes it
#   5. removes the runtime again when this walk fetched it:
#        download  `xcrun simctl runtime delete <id>`, the id being the key of
#                  the version in `xcrun simctl runtime list -j`. On iOS 18.0
#                  and later leave the runtime's asset (about 8 GB) under the asset
#                  root, and the first boot writes a dyld cache folder under the
#                  dyld root (about 3 GB). Both roots are in reclaim_roots.txt.
#                  The removal below lists each root's folders before each
#                  install and, after the delete, removes, as root, each new one
#                  the install and boot left, and checks it is gone. The asset
#                  root is under /System: System Integrity Protection must be off
#                  there, as on GitHub's hosted images, and a machine that says
#                  otherwise is refused by name. A folder that was there before
#                  the install is never touched.
#        package   the folder "iOS <version>.simruntime" under
#                  /Library/Developer/CoreSimulator/Profiles/Runtimes, removed
#                  as root
#   6. prints the free disk
#
# The walk waits for the full first boot (`bootstatus -b`), data migration
# included, because a package's tests use a fully booted device. On GitHub's
# Macs that takes about 1.5 to 5 minutes per version. A terminal status other
# than Finished gets one new device of the same kind, and fails the version the second
# time, naming the status text (boot_lib.sh). A device
# that reports none within IOS_SIMULATOR_BOOT_LIMIT fails the version, naming the
# limit, with the booted devices and the load of the Mac. After Finished the process must exit within
# IOS_SIMULATOR_COMMAND_LIMIT; one that does not is ended there, naming the
# command and the limit. The simctl queries after the boot run under
# IOS_SIMULATOR_COMMAND_LIMIT.
#
# A version that is not a line of the table is refused before anything runs:
# the table is the one list of what the capability accepts.
#
# Inputs, by environment: RUNTIMES (the walk's versions, comma-joined, as the
# row passes the factor's argument).
#
# Overrides for the offline test (boot_runtimes_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   IOS_SIMULATOR_TABLE          the table to read (default runtimes.txt)
#   IOS_SIMULATOR_INSTALL        the install script (default install_runtime.sh)
#   IOS_SIMULATOR_WAIT           the wait after a boot (default wait_simulator.sh)
#   IOS_SIMULATOR_QUIET          what writes off a new iOS 27 device's daemons (default quiet_simulator.sh)
#   IOS_SIMULATOR_PAGE           what shows a page in the device's Safari (default prove_safari_page.sh)
#   IOS_SIMULATOR_AS_ROOT        the command that removes a file as root; set
#                                and empty runs it as the caller (default sudo)
#   IOS_SIMULATOR_RUNTIMES_DIR   folder of package runtimes (default
#                                /Library/Developer/CoreSimulator/Profiles/Runtimes)
#   IOS_SIMULATOR_ASSET_ROOT     the asset root of reclaim_roots.txt (default:
#                                its path there)
#   IOS_SIMULATOR_DYLD_ROOT      the dyld cache root of reclaim_roots.txt (default:
#                                its path there)
#   IOS_SIMULATOR_PLISTBUDDY     the plist reader (default /usr/libexec/PlistBuddy)
#   IOS_SIMULATOR_XCODE_ROOT     folder of the image's Xcode*.app (default /Applications)
#   IOS_SIMULATOR_TMP            folder of the work folder (default RUNNER_TEMP,
#                                else TMPDIR, else /tmp)
#   IOS_SIMULATOR_COMMAND_LIMIT  seconds a short command may run (ios_simulator_limits.sh, default 120)
#   IOS_SIMULATOR_BOOT_LIMIT     seconds a device may take to boot (ios_simulator_limits.sh)
#   IOS_SIMULATOR_VERSION_LIMIT  seconds one version may run (default 1500)
#   IOS_SIMULATOR_REMOVAL_LIMIT  seconds one version's removal may run (default 300)
#   IOS_SIMULATOR_CACHE_LIMIT    seconds the shared cache of a runtime may take (ios_simulator_limits.sh)
#
# Usage: RUNTIMES=15.2,15.4,15.5 boot_runtimes.sh
: "${IOS_SIMULATOR_VERSION_LIMIT:=1500}"   # one runtime's install, boot and verdict
: "${IOS_SIMULATOR_REMOVAL_LIMIT:=300}"   # one runtime's delete and the folders it leaves
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/mac_load.sh"
source "$here/boot_lib.sh"
source "$here/xcode_select.sh"
source "$here/reclaim_assets.sh"

table="${IOS_SIMULATOR_TABLE:-$here/runtimes.txt}"
install_script="${IOS_SIMULATOR_INSTALL:-$here/install_runtime.sh}"
wait_script="${IOS_SIMULATOR_WAIT:-$here/wait_simulator.sh}"
page_script="${IOS_SIMULATOR_PAGE:-$here/prove_safari_page.sh}"
as_root="$(as_root IOS_SIMULATOR)"
runtimes_dir="${IOS_SIMULATOR_RUNTIMES_DIR:-/Library/Developer/CoreSimulator/Profiles/Runtimes}"
plistbuddy="${IOS_SIMULATOR_PLISTBUDDY:-/usr/libexec/PlistBuddy}"
tmp_dir="${IOS_SIMULATOR_TMP:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}"
roots_table="$here/reclaim_roots.txt"

list="${RUNTIMES:-}"
if [ -z "$list" ]; then
  echo "::error::ios-simulator: RUNTIMES names no version to walk; a row that walks passes RUNTIMES=<version>,<version>,…" >&2
  exit 1
fi

# The line of one version in the table: how it is fetched, the model its
# device is made from and the minimum SDK that covers it. Empty when the
# table holds no such line.
line_of() {
  awk -F'\t' -v v="$1" '$0 !~ /^#/ && NF >= 4 && ($1 "") == (v "") { print $2 "\t" $4 "\t" ($6 ""); exit }' "$table"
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
# One Xcode table for the whole walk: the first selection reads the image's
# Xcodes once, and every later selection (and the install script, which
# inherits this file) reads the same table.
export IOS_SIMULATOR_XCODE_TABLE="$work/xcodes.tsv"

# listed <version>: succeeds when the machine lists an available iOS runtime of
# that version (a listed 26.0.1 answers 26.0).
listed() {
  local json
  json="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list runtimes -j)" ||
    { echo "::error::ios-simulator: xcrun simctl list runtimes -j failed" >&2; return 1; }
  jq -e --arg want "$1" '[.runtimes[] | select(.platform == "iOS" and .isAvailable == true)
    | select(.version == $want or (.version | startswith($want + ".")))] | length > 0' <<< "$json" >/dev/null
}

# install_and_prove <version>: fetches the runtime the machine lacks, boots the
# device of the table's model for it, and proves the runtime and Safari are the
# version asked for. Runs under walk_values' time limit, so it speaks by its
# exit status. RUNNER_TEMP is this walk's work folder, not the runner's: the
# install's results belong to one version, and the row's env file must not end
# up naming a device this script has already shut down and deleted. GITHUB_ENV
# is cleared for the same reason: DEVELOPER_DIR belongs to this one version.
install_and_prove() {
  local v="$1" how model min_sdk line rest dev_dir udid booted mm safari sv res name root depth
  line="$(line_of "$v")"
  how="${line%%$'\t'*}"
  rest="${line#*$'\t'}"
  model="${rest%%$'\t'*}"
  min_sdk="${rest#*$'\t'}"
  [ -n "$min_sdk" ] || min_sdk="$v"
  dev_dir="$(select_xcode "$v" "$min_sdk")" || return 1
  export DEVELOPER_DIR="$dev_dir"
  res="$work/result-$v"
  : > "$res"
  reclaim_roots "$roots_table" | while IFS=$'\t' read -r name root depth _ _; do
    folders_of "$root" "$depth" > "$work/before-$name-$v"
  done
  if listed "$v"; then
    echo "iOS $v: already listed by the machine"
    echo listed > "$work/got-$v"
  else
    echo "iOS $v: not listed, the install fetches it ($how)"
    echo "$how" > "$work/got-$v"
  fi
  INPUTS_RUNTIME="$v" INPUTS_MODEL="$model" RESULT_FILE="$res" RUNNER_TEMP="$work" GITHUB_ENV='' bash "$install_script" || return 1
  udid="$(sed -n 's/^udid=//p' "$res")"
  [ -n "$udid" ] || { echo "::error::ios-simulator: $v: the install named no device" >&2; return 1; }
  echo "$udid" > "$work/udid-$v"
  # A runtime of the image has no shared cache in a system pulled from a registry,
  # and without one the phone's WebKit ends at its start. One that is there stays.
  if [ "$(cat "$work/got-$v")" = listed ]; then
    local runtime
    runtime="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list devices -j |
      jq -r --arg u "$udid" '.devices | to_entries[] | select(any(.value[]; .udid == $u)) | .key')" &&
      bounded "$IOS_SIMULATOR_CACHE_LIMIT" xcrun simctl runtime dyld_shared_cache update "$runtime" ||
      { echo "::error::ios-simulator: $v: the shared cache of its runtime was not built" >&2; return 1; }
  fi
  local up=0 booted_udid=""
  boot_device "$v" "$udid" "$work" || up=1
  udid="$booted_udid"
  echo "$udid" > "$work/udid-$v"
  [ "$up" = 0 ] || return 1
  # A booted device leaves the Mac busy; the walk goes on once it answers again.
  bash "$wait_script" "$udid" "$v" || return 1
  booted="$(sed -n 's/^version=//p' "$res")"
  echo "booted runtime $booted"
  case "$booted" in
    "$v" | "$v".*) ;;
    *)
      echo "::error::ios-simulator: the booted runtime '$booted' does not begin with $v" >&2
      return 1
      ;;
  esac
  # The Safari of the line: its own major and minor, or the table's safari column.
  mm="$(awk -F'\t' -v v="$v" '$0 !~ /^#/ && NF >= 9 && ($1 "") == (v "") { print $9; exit }' "$table")"
  [ -n "$mm" ] || mm="$(cut -d. -f1,2 <<< "$v")"
  safari="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl get_app_container "$udid" com.apple.mobilesafari)" ||
    { echo "::error::ios-simulator: $v: xcrun simctl get_app_container failed" >&2; return 1; }
  sv="$("$plistbuddy" -c 'Print :CFBundleShortVersionString' "$safari/Info.plist")"
  echo "Safari $sv"
  case "$sv" in
    "$mm" | "$mm".*) ;;
    *)
      echo "::error::ios-simulator: Safari '$sv' does not begin with $mm" >&2
      return 1
      ;;
  esac
  # A runtime that boots may still open no page, so each one shows a page in Safari.
  IOS_SIMULATOR_UDID="$udid" bash "$page_script" || return 1
}

# remove_one <version> <install status>: shuts the device down and deletes it,
# and takes away a runtime this walk fetched. Runs whatever the install made
# of the version, so a failure leaves no device and no runtime behind.
remove_one() {
  local v="$1" got udid ids listing id deleted name root depth pattern protected bad=0
  got="$(cat "$work/got-$v" 2>/dev/null || echo none)"
  udid="$(cat "$work/udid-$v" 2>/dev/null || true)"
  if [ -n "$udid" ]; then
    bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl shutdown "$udid" || true
    bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl delete "$udid" ||
      { echo "::error::ios-simulator: $v: the device was not deleted" >&2; bad=1; }
  fi
  if [ "$got" != listed ] && [ "$got" != none ]; then
    case "$got" in
      package)
        # $as_root is a command prefix, empty or a word list, never quoted.
        bounded "$IOS_SIMULATOR_COMMAND_LIMIT" $as_root rm -rf "$runtimes_dir/iOS $v.simruntime" ||
          { echo "::error::ios-simulator: $v: the runtime was not removed" >&2; bad=1; }
        ;;
      *)
        listing="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl runtime list -j)" ||
          { echo "::error::ios-simulator: $v: the disk images were not listed" >&2; return 1; }
        ids="$(jq -r --arg want "$v" 'to_entries[] | select(.value.version == $want
          and (.value.platformIdentifier // "com.apple.platform.iphonesimulator") == "com.apple.platform.iphonesimulator") | .key' <<< "$listing")"
        [ -n "$ids" ] ||
          { echo "::error::ios-simulator: $v: no disk image of it in 'xcrun simctl runtime list'" >&2; return 1; }
        for id in $ids; do
          deleted="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl runtime delete "$id" 2>&1)" ||
            { echo "::error::ios-simulator: $v: the runtime was not removed" >&2; bad=1; continue; }
          printf '%s\n' "$deleted"
          while IFS=$'\t' read -r name root depth pattern protected; do
            reclaim_new "$v" "$root" "$depth" "$pattern" "$protected" "$work" "$name" "$IOS_SIMULATOR_COMMAND_LIMIT" "$as_root" || bad=1
          done < <(reclaim_roots "$roots_table")
        done
        [ "$bad" = 0 ] && echo "iOS $v: runtime removed"
        ;;
    esac
  fi
  df -h /
  bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl runtime list || true
  [ "$bad" = 0 ]
}

BOUNDED_SUBJECT=ios-simulator
WALK_SUBJECT=iOS
WALK_TITLE="iOS runtimes booted on one Mac"
export BOUNDED_SUBJECT WALK_SUBJECT WALK_TITLE
walk_values "$list" install_and_prove remove_one "$IOS_SIMULATOR_VERSION_LIMIT" "$IOS_SIMULATOR_REMOVAL_LIMIT"
