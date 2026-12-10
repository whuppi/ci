#!/usr/bin/env bash
# Installs a pinned old iOS simulator runtime and makes a device on it.
#
# The ios-simulator capability's logic for its `runtime` input; action.yml runs
# this script and then boots the device it names. Run it on a macOS runner.
# Apple's own download command (xcodebuild -downloadPlatform) refuses the old
# iOS 15 packages, so the install does by hand what the xcodes tool does for a
# package: it mounts the downloaded disk image, expands the one package in it,
# gives it the install location of a runtime, flattens it again and installs
# it. The package is Apple's public one; its address and sha256 are the
# IOS_RUNTIME_<version>_URL and _SHA256 pins of tool/versions.env, fetched
# through tool/fetch_verified.sh, so a changed file is refused.
#
# The steps, in order: refuse a runtime that is not known (15.5 is the one);
# stop when `xcrun simctl list runtimes` already shows the runtime; fetch the
# disk image into a folder under RUNNER_TEMP; mount it; expand the package;
# unmount and delete the image; add the install location to the package's
# PackageInfo; flatten; delete the expanded folder; install as root; check the
# runtime is listed. Then, unless it exists, create a device named
# ci-<runtime> of the model (INPUTS_MODEL) on the runtime. A model the runtime
# does not have is an error that prints the device types it does have.
#
# Disk: the image is 5.4 GB and a hosted runner has about 44 GB free; the
# image, the expanded package, the flattened package and the installed runtime
# together need about 16 GB while the install runs. That is why each is
# deleted as soon as the next step has it. The mount is detached, and the work
# folder removed, also when a step fails.
#
# Every command that can wait for ever on a broken machine (mount, expand,
# flatten, install, device creation) runs under bounded(): the command is
# started in the background and the script ends it when its time limit runs
# out. macOS ships no timeout command, so this is the bash 3.2 way.
#
# INPUTS_RUNTIME is the runtime to install ('15.5'); INPUTS_MODEL the device
# model ('iPhone 13': the model must exist in that iOS).
#
# Result: when RESULT_FILE names a file, it gets two lines at the end,
#   udid=<id of the device on the runtime>
#   runtime=<the runtime>
#
# Overrides for the offline test (install_runtime_test.sh); each default is what
# a runner uses, so nothing changes when they are unset:
#   IOS_SIMULATOR_AS_ROOT     the command that runs the install as root; set and
#                             empty runs it as the caller (default sudo)
#   IOS_SIMULATOR_FETCH       the download script (default tool/fetch_verified.sh)
#   IOS_SIMULATOR_TMP         folder of the work folder (default RUNNER_TEMP,
#                             else TMPDIR, else /tmp)
#   IOS_SIMULATOR_LIMIT       seconds a short command may run (default 120)
#   IOS_SIMULATOR_LIMIT_LONG  seconds mount, expand, flatten and install may
#                             run (default 900)
#
# Usage: INPUTS_RUNTIME=15.5 INPUTS_MODEL='iPhone 13' install_runtime.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/versions.env"

as_root="$(as_root IOS_SIMULATOR)"
fetch="${IOS_SIMULATOR_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
tmp_dir="${IOS_SIMULATOR_TMP:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}"
limit="${IOS_SIMULATOR_LIMIT:-120}"
limit_long="${IOS_SIMULATOR_LIMIT_LONG:-900}"
known="15.5"

runtime="${INPUTS_RUNTIME:-}"
model="${INPUTS_MODEL:-}"

die() {
  echo "::error::ios-simulator: $*" >&2
  exit 1
}

# bounded <seconds> <command> [args...]: runs the command, ends it with TERM
# (then KILL) when the seconds run out, and returns 124 then. The command's
# output and status are the caller's.
bounded() {
  local secs="$1" pid deadline status=0
  shift
  "$@" &
  pid=$!
  deadline=$((SECONDS + secs))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "::error::ios-simulator: '$*' did not end in $secs seconds" >&2
      kill "$pid" 2>/dev/null || true
      sleep 2
      kill -9 "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.2
  done
  wait "$pid" || status=$?
  return "$status"
}

ok_runtime=""
for v in $known; do
  [ "$runtime" = "$v" ] && ok_runtime="$v"
done
[ -n "$ok_runtime" ] || die "runtime '$runtime' is not known; known runtimes: $known"
[ -n "$model" ] || die "runtime $runtime needs a device model, the input model is empty"

pin="${runtime//./_}"
url_var="IOS_RUNTIME_${pin}_URL"
sha_var="IOS_RUNTIME_${pin}_SHA256"
url="${!url_var:-}"
sha="${!sha_var:-}"
[ -n "$url" ] && [ -n "$sha" ] || die "tool/versions.env pins no $url_var and $sha_var"
runtime_id="com.apple.CoreSimulator.SimRuntime.iOS-${runtime//./-}"
location="/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS $runtime.simruntime"
name="ci-$runtime"

work=""
mnt=""
cleanup() {
  if [ -n "$mnt" ]; then
    bounded "$limit" hdiutil detach "$mnt" -force >/dev/null 2>&1 || true
  fi
  if [ -n "$work" ]; then
    rm -rf "${work:?}"
  fi
}
trap cleanup EXIT

# 0 when the runtime is listed and not marked unavailable.
runtime_listed() {
  local listing
  listing="$(bounded "$limit" xcrun simctl list runtimes)" || die "xcrun simctl list runtimes failed"
  case "$listing" in
    *"$runtime_id"*) ;;
    *) return 1 ;;
  esac
  # A line for this runtime without "unavailable" in it.
  while IFS= read -r line; do
    case "$line" in
      *"$runtime_id"*)
        case "$line" in *unavailable*) ;; *) return 0 ;; esac ;;
    esac
  done <<< "$listing"
  return 1
}

install_runtime() {
  work="$(mktemp -d "$tmp_dir/ios-runtime.XXXXXX")"
  local dmg="$work/runtime.dmg" expanded="$work/expanded" flat="$work/runtime.pkg" pkg="" count=0 f
  echo "iOS $runtime: fetching $url"
  bash "$fetch" "$url" "$sha" "$dmg" || die "the download of the iOS $runtime runtime failed"

  mnt="$work/mnt"
  mkdir -p "$mnt"
  bounded "$limit_long" hdiutil attach -nobrowse -mountpoint "$mnt" "$dmg" >/dev/null || die "hdiutil attach failed"
  for f in "$mnt"/*.pkg; do
    [ -e "$f" ] || continue
    pkg="$f"
    count=$((count + 1))
  done
  [ "$count" -eq 1 ] || die "the disk image holds $count packages, expected one"
  bounded "$limit_long" pkgutil --expand "$pkg" "$expanded" || die "pkgutil --expand failed"
  bounded "$limit" hdiutil detach "$mnt" >/dev/null || die "hdiutil detach failed"
  mnt=""
  rm -f "$dmg"

  # The package says where its files go only when it is made for an Xcode that
  # installs it itself; add the place a runtime lives in.
  sed "s|<pkg-info|<pkg-info install-location=\"$location\"|" "$expanded/PackageInfo" > "$work/PackageInfo.new"
  mv "$work/PackageInfo.new" "$expanded/PackageInfo"
  case "$(cat "$expanded/PackageInfo")" in
    *"install-location=\"$location\""*) ;;
    *) die "the package's PackageInfo has no <pkg-info line to give an install location" ;;
  esac
  bounded "$limit_long" pkgutil --flatten "$expanded" "$flat" || die "pkgutil --flatten failed"
  rm -rf "${expanded:?}"
  # $as_root is a command prefix, empty or a word list, never quoted.
  bounded "$limit_long" $as_root installer -pkg "$flat" -target / || die "installer failed"
  rm -f "$flat"
}

if runtime_listed; then
  echo "iOS $runtime: runtime already installed"
else
  install_runtime
  runtime_listed || die "the runtime $runtime_id is not listed after the install"
  echo "iOS $runtime: runtime installed"
fi

# The device of an earlier run is reused: the line under this runtime's heading
# that begins with the device's name holds its id in the first parentheses.
devices="$(bounded "$limit" xcrun simctl list devices)" || die "xcrun simctl list devices failed"
udid="$(awk -v section="-- iOS $runtime --" -v want="    $name (" '
  /^-- / { in_section = ($0 == section) }
  in_section && index($0, want) == 1 { split($0, parts, "("); sub(/\).*/, "", parts[2]); print parts[2]; exit }
' <<< "$devices")"
if [ -n "$udid" ]; then
  echo "device $name: $udid (already there)"
else
  if ! udid="$(bounded "$limit" xcrun simctl create "$name" "$model" "$runtime_id")"; then
    echo "::error::ios-simulator: no device '$model' on iOS $runtime. Device types of this runtime:" >&2
    xcrun simctl list runtimes -j | jq -r --arg id "$runtime_id" '.runtimes[] | select(.identifier == $id) | .supportedDeviceTypes[].name' >&2 || true
    exit 1
  fi
  echo "device $name: $udid (created, $model)"
fi

write_result udid "$udid"
write_result runtime "$runtime"
