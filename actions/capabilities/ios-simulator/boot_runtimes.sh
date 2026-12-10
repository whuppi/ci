#!/usr/bin/env bash
# Boots every iOS runtime of a runner image, one after the other, on one machine.
#
# One hosted Mac per runtime queues for longer than the work takes, so one Mac
# goes through the runtimes of its image in turn. It takes every line of
# runtimes.txt (the table beside this script) whose runner is INPUTS_IMAGE
# (macos-15 or macos-26), whose class is among INPUTS_CLASSES (words, as the
# `classes` output of actions/matrix-filter gives them) and whose pin is not
# pending, in the table's order. For each line, inside a log group:
#
#   1. notes whether `xcrun simctl list runtimes` already lists the version
#   2. runs install_runtime.sh for it with the line's model, the script the
#      ios-simulator action runs
#   3. boots the device, then fails the version unless the device's runtime
#      version begins with the version and Safari's CFBundleShortVersionString
#      begins with the same major and minor
#   4. shuts the device down and deletes it
#   5. removes the runtime again when the machine did not list it before this
#      script fetched it, so the disk (about 44 GB free on a hosted Mac, 6 to
#      9 GB for a runtime) is never short for the next one:
#        download  `xcrun simctl runtime delete <id>`, the id being the key of
#                  the version in `xcrun simctl runtime list -j`
#        package   the folder "iOS <version>.simruntime" under
#                  /Library/Developer/CoreSimulator/Profiles/Runtimes, removed
#                  as root
#   6. prints the free disk
#
# A version that fails or runs out of its time limit is recorded and the next
# one still runs. At the end one table (version, how it got there, result,
# seconds) goes to standard output and, when GITHUB_STEP_SUMMARY is set, to that
# file as markdown. The exit status is 1 when any version failed, else 0. A
# table with no line for the image and classes says so and exits 0.
#
# Inputs, by environment: INPUTS_IMAGE, INPUTS_CLASSES.
#
# Overrides for the offline test (boot_runtimes_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   IOS_SIMULATOR_TABLE          the table to read (default runtimes.txt)
#   IOS_SIMULATOR_INSTALL        the install script (default install_runtime.sh)
#   IOS_SIMULATOR_AS_ROOT        the command that removes a package runtime as
#                                root; set and empty runs it as the caller
#                                (default sudo)
#   IOS_SIMULATOR_RUNTIMES_DIR   folder of package runtimes (default
#                                /Library/Developer/CoreSimulator/Profiles/Runtimes)
#   IOS_SIMULATOR_PLISTBUDDY     the plist reader (default /usr/libexec/PlistBuddy)
#   IOS_SIMULATOR_TMP            folder of the work folder (default RUNNER_TEMP,
#                                else TMPDIR, else /tmp)
#   IOS_SIMULATOR_LIMIT          seconds a short command may run (default 120)
#   IOS_SIMULATOR_VERSION_LIMIT  seconds one version may run (default 1500)
#
# For one run of a few versions, on a runner or a developer's Mac:
#   IOS_SIMULATOR_ONLY           versions to take, as words (default: every
#                                line of the image and the classes)
#
# Usage: INPUTS_IMAGE=macos-15 INPUTS_CLASSES='base pair-wise' boot_runtimes.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

table="${IOS_SIMULATOR_TABLE:-$here/runtimes.txt}"
install="${IOS_SIMULATOR_INSTALL:-$here/install_runtime.sh}"
as_root="$(as_root IOS_SIMULATOR)"
runtimes_dir="${IOS_SIMULATOR_RUNTIMES_DIR:-/Library/Developer/CoreSimulator/Profiles/Runtimes}"
plistbuddy="${IOS_SIMULATOR_PLISTBUDDY:-/usr/libexec/PlistBuddy}"
tmp_dir="${IOS_SIMULATOR_TMP:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}"
limit="${IOS_SIMULATOR_LIMIT:-120}"
version_limit="${IOS_SIMULATOR_VERSION_LIMIT:-1500}"

image="${INPUTS_IMAGE:-}"
classes="${INPUTS_CLASSES:-}"

die() {
  echo "::error::ios-simulator: $*" >&2
  exit 1
}

case "$image" in
  macos-15 | macos-26) ;;
  *) die "INPUTS_IMAGE is '$image', expected macos-15 or macos-26" ;;
esac

# The process and everything it started, deepest last.
tree_pids() {
  local kid
  echo "$1"
  for kid in $(pgrep -P "$1" 2>/dev/null || true); do
    tree_pids "$kid"
  done
}

# bounded <seconds> <command> [args...]: runs the command (a function too),
# ends it and everything it started with TERM (then KILL) when the seconds run
# out, and returns 124 then. The command's output and status are the caller's.
bounded() {
  local secs="$1" pid deadline status=0 all p
  shift
  "$@" &
  pid=$!
  deadline=$((SECONDS + secs))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "::error::ios-simulator: '$*' did not end in $secs seconds" >&2
      all="$(tree_pids "$pid")"
      for p in $all; do kill "$p" 2>/dev/null || true; done
      sleep 2
      for p in $all; do kill -9 "$p" 2>/dev/null || true; done
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.2
  done
  wait "$pid" || status=$?
  return "$status"
}

work="$(mktemp -d "$tmp_dir/ios-boot.XXXXXX")"
trap 'rm -rf "${work:?}"' EXIT

# The lines to boot: version, how, model, in the table's order.
pending=" "
while IFS= read -r line; do
  case "$line" in "# pin pending: "*) pending="$pending$(cut -d' ' -f4 <<< "$line") " ;; esac
done < "$table"
picked=""
while IFS=$'\t' read -r version how runner class model; do
  [ "$runner" = "$image" ] || continue
  case " $classes " in *" $class "*) ;; *) continue ;; esac
  case "$pending" in *" $version "*) continue ;; esac
  if [ -n "${IOS_SIMULATOR_ONLY:-}" ]; then
    case " $IOS_SIMULATOR_ONLY " in *" $version "*) ;; *) continue ;; esac
  fi
  picked="$picked$version"$'\t'"$how"$'\t'"$model"$'\n'
done < <(awk '$0 !~ /^#/ && NF' "$table")

if [ -z "$picked" ]; then
  echo "ios-simulator: no line of $(basename "$table") is for $image with the classes '$classes'; nothing to boot"
  exit 0
fi

# listed <version>: succeeds when the machine lists an available iOS runtime of
# that version (a listed 26.0.1 answers 26.0).
listed() {
  local json
  json="$(bounded "$limit" xcrun simctl list runtimes -j)" || die "xcrun simctl list runtimes -j failed"
  jq -e --arg want "$1" '[.runtimes[] | select(.platform == "iOS" and .isAvailable == true)
    | select(.version == $want or (.version | startswith($want + ".")))] | length > 0' <<< "$json" > /dev/null
}

# check_version <version> <model> <result file>: installs, boots and checks the
# device of one version. Runs under bounded(), so it speaks by its exit status.
check_version() {
  local v="$1" model="$2" res="$3" udid runtimes id booted mm safari sv
  INPUTS_RUNTIME="$v" INPUTS_MODEL="$model" RESULT_FILE="$res" bash "$install" || return 1
  udid="$(sed -n 's/^udid=//p' "$res")"
  [ -n "$udid" ] || { echo "::error::ios-simulator: $v: the install named no device"; return 1; }
  xcrun simctl bootstatus "$udid" -b || { echo "::error::ios-simulator: $v: the device did not boot"; return 1; }
  echo "iOS $v: booted; asking the machine for its runtimes"
  runtimes="$(xcrun simctl list runtimes -j)"
  echo "iOS $v: asking for the booted devices"
  id="$(xcrun simctl list devices booted -j | jq -r --arg u "$udid" '.devices | to_entries[] | select(any(.value[]; .udid == $u)) | .key')"
  booted="$(jq -r --arg id "$id" '.runtimes[] | select(.identifier == $id) | .version' <<< "$runtimes")"
  echo "booted runtime $booted"
  case "$booted" in
    "$v" | "$v".*) ;;
    *) echo "::error::ios-simulator: the booted runtime '$booted' does not begin with $v"; return 1 ;;
  esac
  mm="$(cut -d. -f1,2 <<< "$v")"
  safari="$(xcrun simctl get_app_container "$udid" com.apple.mobilesafari)"
  sv="$("$plistbuddy" -c 'Print :CFBundleShortVersionString' "$safari/Info.plist")"
  echo "Safari $sv"
  case "$sv" in
    "$mm" | "$mm".*) ;;
    *) echo "::error::ios-simulator: Safari '$sv' does not begin with $mm"; return 1 ;;
  esac
}

# disk_report: the free disk, the disk images the simulator service still
# holds, and the size of each folder a runtime can leave something in.
disk_report() {
  local d
  df -h /
  bounded "$limit" xcrun simctl runtime list || true
  for d in /Library/Developer/CoreSimulator/Images /Library/Developer/CoreSimulator/Volumes \
    /Library/Developer/CoreSimulator/Cryptex /Library/Developer/CoreSimulator/Caches \
    /Library/Developer/CoreSimulator/Profiles/Runtimes "$HOME/Library/Developer/CoreSimulator" \
    "$HOME/Library/Developer/Xcode" "$HOME/Library/Caches" \
    /System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime /private/var/folders; do
    [ -d "$d" ] || continue
    # $as_root is a command prefix, empty or a word list, never quoted.
    bounded "$limit" $as_root du -sh "$d" 2>/dev/null || true
  done
}

# remove_runtime <version> <how>: removes a runtime this script fetched.
remove_runtime() {
  local v="$1" how="$2" ids listing id
  case "$how" in
    package)
      # $as_root is a command prefix, empty or a word list, never quoted.
      bounded "$limit" $as_root rm -rf "$runtimes_dir/iOS $v.simruntime"
      ;;
    *)
      listing="$(bounded "$limit" xcrun simctl runtime list -j)" || return 1
      ids="$(jq -r --arg want "$v" 'to_entries[] | select(.value.version == $want) | .key' <<< "$listing")"
      [ -n "$ids" ] || { echo "::error::ios-simulator: $v: no disk image of it in 'xcrun simctl runtime list'"; return 1; }
      for id in $ids; do
        bounded "$limit" xcrun simctl runtime delete "$id" || return 1
      done
      ;;
  esac
}

rows=""
failed=0
while IFS=$'\t' read -r version how model; do
  [ -n "$version" ] || continue
  echo "::group::iOS $version"
  start=$SECONDS
  res="$work/result-$version"
  : > "$res"
  if listed "$version"; then
    got=listed
    echo "iOS $version: already listed by the machine"
  else
    got="$how"
    echo "iOS $version: not listed, the install fetches it ($how)"
  fi
  result=ok
  status=0
  bounded "$version_limit" check_version "$version" "$model" "$res" || status=$?
  case "$status" in
    0) ;;
    124) result="timed out after ${version_limit}s" ;;
    *) result=failed ;;
  esac
  udid="$(sed -n 's/^udid=//p' "$res")"
  if [ -n "$udid" ]; then
    bounded "$limit" xcrun simctl shutdown "$udid" || true
    bounded "$limit" xcrun simctl delete "$udid" || { echo "::error::ios-simulator: $version: the device was not deleted"; result="$result, device not deleted"; }
  fi
  if [ "$got" != listed ]; then
    if remove_runtime "$version" "$how"; then
      echo "iOS $version: runtime removed"
    else
      echo "::error::ios-simulator: $version: the runtime was not removed"
      result="$result, runtime not removed"
    fi
  fi
  disk_report
  echo "::endgroup::"
  [ "$result" = ok ] || failed=1
  rows="$rows$version"$'\t'"$got"$'\t'"$result"$'\t'"$((SECONDS - start))"$'\n'
done <<< "$picked"

printf '\n%-9s %-9s %-40s %s\n' version "from" result seconds
while IFS=$'\t' read -r v g r s; do
  [ -n "$v" ] || continue
  printf '%-9s %-9s %-40s %s\n' "$v" "$g" "$r" "$s"
done <<< "$rows"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### iOS runtimes booted on $image"
    echo
    echo "| version | from | result | seconds |"
    echo "| --- | --- | --- | --- |"
    while IFS=$'\t' read -r v g r s; do
      [ -n "$v" ] || continue
      echo "| $v | $g | $r | $s |"
    done <<< "$rows"
  } >> "$GITHUB_STEP_SUMMARY"
fi

exit "$failed"
