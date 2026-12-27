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
#   3. boots the device, then fails the version unless the device's runtime
#      version begins with the version and Safari's CFBundleShortVersionString
#      begins with the same major and minor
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
# than Finished fails the version at once, naming the status text. Progress
# without a terminal status is not a hang: bootstatus runs under the version's
# time limit (IOS_SIMULATOR_VERSION_LIMIT, whose timeout names a hang) until
# it reports a terminal status. After Finished the process must exit within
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
#   IOS_SIMULATOR_VERSION_LIMIT  seconds one version may run (default 1500)
#   IOS_SIMULATOR_REMOVAL_LIMIT  seconds one version's removal may run (default 300)
#   IOS_SIMULATOR_SAMPLE_LIMIT  seconds a `fresh` line is watched after its boot (default 300)
#
# Usage: RUNTIMES=15.2,15.4,15.5 boot_runtimes.sh
: "${IOS_SIMULATOR_VERSION_LIMIT:=1500}"   # one runtime's install, boot and verdict
: "${IOS_SIMULATOR_REMOVAL_LIMIT:=300}"   # one runtime's delete and the folders it leaves
: "${IOS_SIMULATOR_SAMPLE_LIMIT:=300}"    # seconds the machine is watched after the boot of a `fresh` line
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/xcode_select.sh"
source "$here/reclaim_assets.sh"

table="${IOS_SIMULATOR_TABLE:-$here/runtimes.txt}"
install_script="${IOS_SIMULATOR_INSTALL:-$here/install_runtime.sh}"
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
  json="$(bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list runtimes -j)" ||
    { echo "::error::ios-simulator: xcrun simctl list runtimes -j failed" >&2; return 1; }
  jq -e --arg want "$1" '[.runtimes[] | select(.platform == "iOS" and .isAvailable == true)
    | select(.version == $want or (.version | startswith($want + ".")))] | length > 0' <<< "$json" >/dev/null
}

# terminal_status <log>: prints bootstatus's terminal status line and the text
# that follows it, tab separated, when the log holds an isTerminal=YES status.
# Returns 1 when no terminal status has been printed yet.
terminal_status() {
  local line text
  line="$(grep -m1 'isTerminal=YES' "$1" || true)"
  [ -n "$line" ] || return 1
  text="$(awk 'found { s = $0; sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); if (s != "") { print s; exit } } /isTerminal=YES/ { found = 1 }' "$1")"
  printf '%s\t%s\n' "$line" "$text"
}

# stop_tree <pid>: ends a process and everything it started, as bounded does.
stop_tree() {
  local all p
  all="$(_bounded_tree "$1")"
  for p in $all; do kill "$p" 2>/dev/null || true; done
  _bounded_gone "$all" "$(clock_at "$_BOUNDED_GRACE")"
  for p in $all; do
    if kill -0 "$p" 2>/dev/null; then kill -9 "$p" 2>/dev/null || true; fi
  done
}

# bootstatus_wait <version> <udid>: runs bootstatus for the device, streaming
# its output, and fails at once when it reports a terminal status whose text
# is not Finished. Progress without a terminal status is not bounded here: a
# healthy first boot takes minutes, and the walk's version time limit is its
# outer guard. Once Finished is printed, the process must exit within
# IOS_SIMULATOR_COMMAND_LIMIT, or it is ended there naming the command and the
# limit. Returns 1 with a message naming the version and status.
bootstatus_wait() {
  local v="$1" udid="$2"
  local log="$work/bootstatus-$v.log" status_file="$work/bootstatus-$v.status"
  local pid off=0 size st=0 terminal tline ttext finished_deadline=""
  : > "$log"
  rm -f "$status_file"
  (xcrun simctl bootstatus "$udid" -b > "$log" 2>&1
   echo "$?" > "$status_file") &
  pid=$!
  while [ ! -s "$status_file" ]; do
    size="$(wc -c < "$log" 2>/dev/null | tr -d ' ')"
    if [ "${size:-0}" -gt "$off" ]; then
      dd if="$log" bs=1 skip="$off" count="$((size - off))" 2>/dev/null || true
      off="$size"
    fi
    if terminal="$(terminal_status "$log")"; then
      IFS=$'\t' read -r tline ttext <<< "$terminal"
      if [ -n "$ttext" ] && [ "$ttext" != Finished ]; then
        stop_tree "$pid"
        wait "$pid" 2>/dev/null || true
        echo "::error::ios-simulator: $v: the device did not boot: $tline $ttext" >&2
        return 1
      fi
      if [ "$ttext" = Finished ]; then
        if [ -z "$finished_deadline" ]; then
          finished_deadline="$(clock_at "$IOS_SIMULATOR_COMMAND_LIMIT")"
        elif clock_past "$(clock_at)" "$finished_deadline"; then
          stop_tree "$pid"
          wait "$pid" 2>/dev/null || true
          echo "::error::ios-simulator: $v: the device did not boot: 'xcrun simctl bootstatus $udid -b' did not end in $IOS_SIMULATOR_COMMAND_LIMIT seconds after Finished" >&2
          return 1
        fi
      fi
    fi
    sleep 0.1
  done
  wait "$pid" || true
  st="$(cat "$status_file")"
  size="$(wc -c < "$log" 2>/dev/null | tr -d ' ')"
  if [ "${size:-0}" -gt "$off" ]; then
    dd if="$log" bs=1 skip="$off" count="$((size - off))" 2>/dev/null || true
  fi
  if terminal="$(terminal_status "$log")"; then
    IFS=$'\t' read -r tline ttext <<< "$terminal"
    if [ -n "$ttext" ] && [ "$ttext" != Finished ]; then
      echo "::error::ios-simulator: $v: the device did not boot: $tline $ttext" >&2
      return 1
    fi
  fi
  if [ "$st" != 0 ]; then
    echo "::error::ios-simulator: $v: the device did not boot (exit $st)" >&2
    return 1
  fi
}

# The evidence of a `fresh` line: every 30 seconds after the boot, the machine's
# one-minute load and what one simctl call costs on it.
sample_load() {
  local start=$SECONDS at took status load wait left
  echo "after boot: seconds, one-minute load, seconds of 'simctl list runtimes -j' (exit status)"
  while [ $((SECONDS - start)) -lt "$IOS_SIMULATOR_SAMPLE_LIMIT" ]; do
    at=$SECONDS
    load="$(uptime | sed 's/.*load average[s]*: *//' | awk '{ print $1 }')"
    status=0
    bounded "$IOS_SIMULATOR_SAMPLE_LIMIT" xcrun simctl list runtimes -j > /dev/null 2>&1 || status=$?
    took=$((SECONDS - at))
    echo "after boot: $((at - start)), $load, $took (exit $status)"
    wait=$((30 - took % 30))
    left=$((start + IOS_SIMULATOR_SAMPLE_LIMIT - SECONDS))
    [ "$wait" -le "$left" ] || wait=$left
    [ "$wait" -le 0 ] || sleep "$wait"
  done
}

# install_and_prove <version>: fetches the runtime the machine lacks, boots the
# device of the table's model for it, and proves the runtime and Safari are the
# version asked for. Runs under walk_values' time limit, so it speaks by its
# exit status. RUNNER_TEMP is this walk's work folder, not the runner's: the
# install's results belong to one version, and the row's env file must not end
# up naming a device this script has already shut down and deleted. GITHUB_ENV
# is cleared for the same reason: DEVELOPER_DIR belongs to this one version.
install_and_prove() {
  local v="$1" how model min_sdk line rest dev_dir udid runtimes id booted mm safari sv res name root depth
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
  if [ "$how" = fresh ]; then
    echo "iOS $v: the machine's copy, when it has one, is replaced by a download"
    echo "$how" > "$work/got-$v"
  elif listed "$v"; then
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
  bootstatus_wait "$v" "$udid" || return 1
  [ "$how" != fresh ] || sample_load
  runtimes="$(bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list runtimes -j)" ||
    { echo "::error::ios-simulator: $v: xcrun simctl list runtimes -j failed" >&2; return 1; }
  id="$(bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list devices booted -j | jq -r --arg u "$udid" '.devices | to_entries[] | select(any(.value[]; .udid == $u)) | .key')" ||
    { echo "::error::ios-simulator: $v: xcrun simctl list devices booted -j failed" >&2; return 1; }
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
  safari="$(bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl get_app_container "$udid" com.apple.mobilesafari)" ||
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
        listing="$(bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl runtime list -j)" ||
          { echo "::error::ios-simulator: $v: the disk images were not listed" >&2; return 1; }
        ids="$(jq -r --arg want "$v" 'to_entries[] | select(.value.version == $want
          and (.value.platformIdentifier // "com.apple.platform.iphonesimulator") == "com.apple.platform.iphonesimulator") | .key' <<< "$listing")"
        [ -n "$ids" ] ||
          { echo "::error::ios-simulator: $v: no disk image of it in 'xcrun simctl runtime list'" >&2; return 1; }
        for id in $ids; do
          deleted="$(bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl runtime delete "$id" 2>&1)" ||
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
