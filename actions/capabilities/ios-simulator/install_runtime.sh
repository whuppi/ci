#!/usr/bin/env bash
# Finds or installs an iOS simulator runtime and makes a device on it.
#
# The ios-simulator capability's logic for its `runtime` input; action.yml runs
# this script and then boots the device it names. Run it on a macOS runner.
# INPUTS_RUNTIME says what is wanted:
#
#   newest          the newest iOS runtime `xcrun simctl list runtimes -j` shows
#                   as available that has the model; nothing is downloaded
#   a version of runtimes.txt (the table beside this script, one line per
#                   iOS the capability accepts), such as 18.6 or 17.5: a runtime
#                   the machine already lists (a listed 26.0.1 answers 26.0) is
#                   used as it is; any other is fetched as the table says:
#                   `package` (iOS 15: Apple's pinned package, installed by
#                   hand, below) or `download`
#                   (`xcodebuild -downloadPlatform iOS -buildVersion <version>`,
#                   which must then list the runtime)
#   anything else   refused before any command runs, with the table's versions
#
# A runtime that Apple's command fetches is not hash-pinned by this repository:
# it comes through the system vendor's own channel, as the runtimes on a runner
# image do. A package is pinned and hash-verified; one whose sha256 is not in
# tool/versions.env is refused.
#
# Apple's command needs no sign-in on a hosted runner (measured for 16.4, 17.5
# and 18.2), but it fails with exit 70 and "Unable to connect to simulator" when
# the simulator service is not up yet. So `xcrun simctl list runtimes`, which
# starts that service, runs before every download; when the download still
# exits 70 with that text, it is tried once more after another list. The newest
# Xcode of the machine is asked first, whichever Xcode boots the runtime, and the next
# lower one when it does not know the option or does not have the version. An Xcode
# that knows -architectureVariant is asked with it first, then without. Any other
# failure is printed with the command's own output and is not retried. An 8.7 GB
# runtime came at 4.5 GB in 80 seconds on a hosted Mac, about three minutes in
# all; the download is bounded by the long limit below.
#
# A package: Apple's own download command (xcodebuild -downloadPlatform)
# refuses the old iOS 15 packages, so the install does by hand what the xcodes
# tool does for a package: it mounts the downloaded disk image, expands the one
# package in it, gives it the install location of a runtime, flattens it again
# and installs it. The package is Apple's public one; its address and sha256 are
# the IOS_RUNTIME_<version>_URL and _SHA256 pins of tool/versions.env, fetched
# through tool/fetch_verified.sh, so a changed file is refused.
# Its steps: fetch the disk image into a folder under RUNNER_TEMP; mount it;
# expand the package; unmount and delete the image; add the install location to
# the package's PackageInfo; flatten; delete the expanded folder; install as
# root; check the runtime is listed.
#
# Then, for every path, unless it exists, a device named ci-<version> of the
# model (INPUTS_MODEL) is created on the runtime, <version> being the version
# `simctl` reports for it. A model the runtime does not have is an error that
# prints the device types it does have.
#
# Disk: a package image is 5.4 GB and a hosted runner has about 44 GB free; the
# image, the expanded package, the flattened package and the installed runtime
# together need about 16 GB while the install runs. That is why each is
# deleted as soon as the next step has it. The mount is detached, and the work
# folder removed, also when a step fails.
#
# Every command that can wait for ever on a broken machine (mount, expand,
# flatten, install, download, device creation) runs under bounded() of
# tool/ci/capability_lib.sh: the command is started in the background and ends
# when its time limit runs out. macOS ships no timeout command, so the library
# holds that one bash 3.2 definition for every script here.
#
# INPUTS_RUNTIME is the runtime wanted; INPUTS_MODEL the device model ('iPhone
# 13': the model must exist in that iOS).
#
# The Xcode: xcode_select.sh reads the image's Xcode folders and chooses the
# Xcode whose iOS Simulator SDK covers the runtime (the lowest SDK at least the
# table's sdk for the version, the newest Xcode among those), sets
# DEVELOPER_DIR to it for this script's commands but Apple's download, and
# writes DEVELOPER_DIR to GITHUB_ENV so every later step of the row uses the
# same Xcode, and fails before any install when no Xcode covers the runtime,
# naming it and the Xcodes found.
#
# Result: when RESULT_FILE names a file, it gets five lines at the end,
#   udid=<id of the device on the runtime>
#   runtime=<INPUTS_RUNTIME as asked>
#   version=<the runtime's version as simctl reports it, such as 26.0.1>
#   build=<the runtime's build, such as 23A8464>
#   developer_dir=<the chosen Xcode's DEVELOPER_DIR>
# When GITHUB_ENV names a file, DEVELOPER_DIR=<that developer_dir> is appended
# to it for every later step of the row (the boot and the test).
#
# Overrides for the offline test (install_runtime_test.sh); each default is what
# a runner uses, so nothing changes when they are unset:
#   IOS_SIMULATOR_AS_ROOT     the command that runs the install as root; set and
#                             empty runs it as the caller (default sudo)
#   IOS_SIMULATOR_FETCH       the download script (default tool/fetch_verified.sh)
#   IOS_SIMULATOR_TABLE       the table of runtimes (default runtimes.txt beside this script)
#   IOS_SIMULATOR_XCODE_ROOT  folder of the image's Xcode*.app (default /Applications)
#   IOS_SIMULATOR_TMP         folder of the work folder (default RUNNER_TEMP,
#                             else TMPDIR, else /tmp)
#   IOS_SIMULATOR_COMMAND_LIMIT  seconds a short command may run (ios_simulator_limits.sh, default 120)
#   IOS_SIMULATOR_INSTALL_LIMIT  seconds mount, expand, flatten, install and the
#                                download may run (default 900)
#   IOS_SIMULATOR_CACHE_LIMIT    (ios_simulator_limits.sh) seconds the shared cache of a fetched runtime may
#                                take (default 600)
#   IOS_SIMULATOR_CATALOG_PAUSES the seconds waited before each further question while Apple's catalog of
#                                runtimes is not reached, a word each (default "60 180 300")
#
# Usage: INPUTS_RUNTIME=15.5 INPUTS_MODEL='iPhone 13' install_runtime.sh
: "${IOS_SIMULATOR_INSTALL_LIMIT:=900}"   # seconds mount, expand, flatten, install and the download may run
: "${IOS_SIMULATOR_CATALOG_PAUSES:=60 180 300}"
: "${IOS_SIMULATOR_HOST_LIMIT:=30}"       # seconds one question about Apple's hosts may take, so a dead network ends it
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
table="${IOS_SIMULATOR_TABLE:-$here/runtimes.txt}"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/xcode_select.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/versions.env"

as_root="$(as_root IOS_SIMULATOR)"
fetch="${IOS_SIMULATOR_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
tmp_dir="${IOS_SIMULATOR_TMP:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}"

runtime="${INPUTS_RUNTIME:-}"
model="${INPUTS_MODEL:-}"

die() {
  echo "::error::ios-simulator: $*" >&2
  exit 1
}

# The library defines bounded(); its line that names a killed command says who.
BOUNDED_SUBJECT=ios-simulator
export BOUNDED_SUBJECT

# The input decides the mode before any command runs: newest, or the `how` of
# the version's line in runtimes.txt (package or download); anything else is
# refused with the table's versions.
if [ "$runtime" = newest ]; then
  mode=newest
else
  mode="$(awk -F'\t' -v v="$runtime" '$0 !~ /^#/ && NF >= 3 && ($1 "") == (v "") { print $2; exit }' "$table")"
  case "$mode" in
    package | download) ;;
    *)
      versions="$(awk -F'\t' '$0 !~ /^#/ && NF >= 3 { printf "%s%s", sep, $1; sep = " " }' "$table")"
      die "runtime '$runtime' is not accepted; accepted: newest, or a version of runtimes.txt: $versions"
      ;;
  esac
fi
[ -n "$model" ] || die "runtime $runtime needs a device model, the input model is empty"

developer_dir=""
min_sdk=""
if [ "$mode" != newest ]; then
  min_sdk="$(awk -F'\t' -v v="$runtime" '$0 !~ /^#/ && NF >= 6 && ($1 "") == (v "") { print $6; exit }' "$table")"
  [ -n "$min_sdk" ] || min_sdk="$runtime"
  developer_dir="$(select_xcode "$runtime" "$min_sdk")" || exit 1
  export DEVELOPER_DIR="$developer_dir"
fi

work=""
mnt=""
cleanup() {
  if [ -n "$mnt" ]; then
    bounded "$IOS_SIMULATOR_COMMAND_LIMIT" hdiutil detach "$mnt" -force >/dev/null 2>&1 || true
  fi
  if [ -n "$work" ]; then
    rm -rf "${work:?}"
  fi
}
trap cleanup EXIT

make_work() {
  [ -n "$work" ] || work="$(mktemp -d "$tmp_dir/ios-runtime.XXXXXX")"
}

# Reads the runtimes into runtimes_json and sets listed_id and listed_version to
# the newest available iOS runtime that is wanted, or to nothing. wanted is the
# version asked for (a listed 26.0.1 answers 26.0), or empty for `newest`. A
# runtime can be made for one phone alone (iOS 27.1 is iPhone Duo's), so `newest`
# is the newest runtime that has the model, and each newer one passed over is
# said with the phones it has. Among runtimes of one version the one that has the
# model is taken, and the output says which.
runtimes_json=""
listed_id=""
listed_version=""
listed_build=""
list_runtime() {
  local wanted="$1" line
  runtimes_json="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list runtimes -j)" || die "xcrun simctl list runtimes -j failed"
  line="$(jq -r --arg want "$wanted" --arg model "$model" '
    [.runtimes[] | select(.platform == "iOS" and .isAvailable == true)
      | select(if $want == "" then any(.supportedDeviceTypes[]?; .name == $model)
        else .version == $want or (.version | startswith($want + ".")) end)]
    | sort_by([(.version | split(".") | map(tonumber? // 0)), any(.supportedDeviceTypes[]?; .name == $model)])
    | last // empty
    | "\(.identifier) \(.version) \(.buildversion // "")"' <<< "$runtimes_json")" || die "the list of runtimes is not JSON"
  read -r listed_id listed_version listed_build <<< "$line" || true
  [ -n "$line" ] || return 0  # passes: nothing of the wanted version is listed
  jq -r --arg id "$listed_id" --arg version "$listed_version" --arg model "$model" '
    def build: .buildversion // .identifier;
    [.runtimes[] | select(.platform == "iOS" and .isAvailable == true and .version == $version)]
    | if length < 2 then empty else
        "iOS \($version): took build \(map(select(.identifier == $id)) | first | build) for \($model), passed over \(map(select(.identifier != $id) | build) | join(" "))"
      end' <<< "$runtimes_json"
  [ -z "$wanted" ] || return 0  # passes: a version that was asked for passes over no newer one
  jq -r --arg version "$listed_version" --arg model "$model" '
    def key: split(".") | map(tonumber? // 0);
    [.runtimes[] | select(.platform == "iOS" and .isAvailable == true and (.version | key) > ($version | key))]
    | sort_by(.version | key) | reverse[]
    | "iOS \(.version) passed over for iOS \($version): it has no \($model), only \([.supportedDeviceTypes[]?.name] | join(", "))"' <<< "$runtimes_json"
}

install_package() {
  local url_var="IOS_RUNTIME_${runtime//./_}_URL" sha_var="IOS_RUNTIME_${runtime//./_}_SHA256"
  local url="${!url_var:-}" sha="${!sha_var:-}"
  [ -n "$url" ] && [ -n "$sha" ] || die "tool/versions.env pins no $url_var and $sha_var"
  local location="/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS $runtime.simruntime"
  make_work
  local dmg="$work/runtime.dmg" expanded="$work/expanded" flat="$work/runtime.pkg" pkg="" count=0 f
  echo "iOS $runtime: fetching $url"
  bash "$fetch" "$url" "$sha" "$dmg" || die "the download of the iOS $runtime runtime failed"

  mnt="$work/mnt"
  mkdir -p "$mnt"
  bounded "$IOS_SIMULATOR_INSTALL_LIMIT" hdiutil attach -nobrowse -mountpoint "$mnt" "$dmg" >/dev/null || die "hdiutil attach failed"
  for f in "$mnt"/*.pkg; do
    [ -e "$f" ] || continue  # passes: a pattern that matched no file; an empty result fails below
    pkg="$f"
    count=$((count + 1))
  done
  [ "$count" -eq 1 ] || die "the disk image holds $count packages, expected one"
  bounded "$IOS_SIMULATOR_INSTALL_LIMIT" pkgutil --expand "$pkg" "$expanded" || die "pkgutil --expand failed"
  bounded "$IOS_SIMULATOR_COMMAND_LIMIT" hdiutil detach "$mnt" >/dev/null || die "hdiutil detach failed"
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
  bounded "$IOS_SIMULATOR_INSTALL_LIMIT" pkgutil --flatten "$expanded" "$flat" || die "pkgutil --flatten failed"
  rm -rf "${expanded:?}"
  # $as_root is a command prefix, empty or a word list, never quoted.
  bounded "$IOS_SIMULATOR_INSTALL_LIMIT" $as_root installer -pkg "$flat" -target / || die "installer failed"
  rm -f "$flat"
}

# Runs in a background subshell under bounded(); exec lets the time limit end
# xcodebuild itself. DEVELOPER_DIR is the Xcode that is asked.
run_download() {
  exec xcodebuild -downloadPlatform iOS -buildVersion "$runtime" "$@" > "$work/download.log" 2>&1
}

# knows_variant <developer_dir>: whether this Xcode's help names -architectureVariant.
knows_variant() {
  local help
  help="$(DEVELOPER_DIR="$1" bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcodebuild -help 2>&1 || true)"
  grep -F -- '-architectureVariant' <<< "$help" > /dev/null
}

# `simctl list runtimes` starts the simulator service, which Apple's download
# needs as the first simulator command of a job.
start_service() {
  bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list runtimes > /dev/null || die "xcrun simctl list runtimes failed"
}

# Prints what the download said: all of a short answer, the first 15 and the last 40
# lines of a long one, since the reason can stand before pages of help. xcodebuild
# writes its progress with carriage returns, thousands to a line.
download_answer() {
  tr '\r' '\n' < "$work/download.log" | awk '{ line[NR] = $0 } END {
    for (i = 1; i <= NR; i++) {
      if (NR <= 60 || i <= 15 || i > NR - 40) print line[i]
      else if (i == 16) print "… " (NR - 55) " lines left out …"
    } }' >&2
}

# Apple's hosts of the software catalogs and of Xcode's components: the name as this Mac
# resolves it, and the answer to one request.
say_apple_hosts() {
  local host address code
  for host in mesu.apple.com gdmf.apple.com devimages-cdn.apple.com; do
    address="$(bounded_out "$IOS_SIMULATOR_HOST_LIMIT" dscacheutil -q host -a name "$host" 2>/dev/null | awk '/_address:/ { print $2 }' | sed -n 1,3p | tr '\n' ' ')" || address=""
    code="$(bounded_out "$IOS_SIMULATOR_HOST_LIMIT" curl -sS -o /dev/null --max-time 20 -w '%{http_code}' "https://$host/" 2>&1 | tr '\n' ' ')" || true
    echo "iOS $runtime: $host resolves to ${address:-nothing}; a request answers: $code"
  done
}

# ask_xcode <developer_dir> <name> [<option>…]: one question to one Xcode, tried once
# more when the simulator service was not up, and again after each pause of
# IOS_SIMULATOR_CATALOG_PAUSES while Apple's catalog is not reached. Returns 0 when the download ended well, 2
# when this Xcode does not know an option or does not have the version, and ends the
# script otherwise.
ask_xcode() {
  local dev="$1" name="$2" status asked_service="" asked_catalog=0 pauses
  shift 2
  read -r -a pauses <<< "$IOS_SIMULATOR_CATALOG_PAUSES"
  while :; do
    start_service
    echo "iOS $runtime: xcodebuild -downloadPlatform iOS -buildVersion $runtime${*:+ $*} ($name)"
    status=0
    DEVELOPER_DIR="$dev" bounded "$IOS_SIMULATOR_INSTALL_LIMIT" run_download "$@" || status=$?
    if [ "$status" -eq 0 ]; then
      tr '\r' '\n' < "$work/download.log" | tail -n 3
      return 0  # passes: the download succeeded
    fi
    if [ -z "$asked_service" ] && [ "$status" -eq 70 ] && grep -F 'Unable to connect to simulator' "$work/download.log" > /dev/null; then
      asked_service=1
      echo "iOS $runtime: the simulator service was not up; trying once more"
      continue
    fi
    # The catalog is Apple's list of runtimes, fetched before any download. Its failure
    # names no host, so what this Mac gets from Apple's hosts is printed with it.
    if [ "$asked_catalog" -lt "${#pauses[@]}" ] && grep -F 'Failed fetching catalog' "$work/download.log" > /dev/null; then
      download_answer
      say_apple_hosts
      echo "::warning::ios-simulator: iOS $runtime: Apple's catalog of runtimes was not reached; asking again in ${pauses[$asked_catalog]} seconds"
      sleep "${pauses[$asked_catalog]}"
      asked_catalog=$((asked_catalog + 1))
      continue
    fi
    break
  done
  download_answer
  # 64 is the exit code of a command line that xcodebuild does not understand.
  if [ "$status" -eq 64 ] || grep -F 'is not available for download' "$work/download.log" > /dev/null; then
    echo "iOS $runtime: $name cannot download it${*:+ with $*} (exit $status); its answer is above" >&2
    return 2
  fi
  die "xcodebuild -downloadPlatform iOS -buildVersion $runtime of $name failed (exit $status); its output is above"
}

# Asks the newest Xcode first and then the next lower one. Xcode 26 has two images of an
# iOS 26, and by the version alone it answers that there is none, so an Xcode that knows
# the option is asked for the image of this Mac's processor first. An older iOS has one
# image, which it finds without the option.
download_runtime() {
  local dev name asked="" status variant=universal
  [ "$(uname -m)" != arm64 ] || variant=arm64
  make_work
  while IFS=$'\t' read -r dev name; do
    if knows_variant "$dev"; then
      status=0
      ask_xcode "$dev" "$name" -architectureVariant "$variant" < /dev/null || status=$?
      [ "$status" -ne 0 ] || return 0  # passes: this Xcode downloaded it
    fi
    status=0
    ask_xcode "$dev" "$name" < /dev/null || status=$?
    [ "$status" -ne 0 ] || return 0  # passes: this Xcode downloaded it
    asked="$asked${asked:+, }$name"
  done <<< "$(xcodes_newest_first)"
  die "no Xcode of this machine can download iOS $runtime; asked: ${asked:-none}; their answers are above"
}

# Builds the shared cache of the system libraries of the runtime just fetched. Without it
# the first boot runs while the Mac builds it: the data migration of iOS 26.3.1 took 265
# to 443 seconds in five first boots on a hosted Mac, and 51 on the next device; three others of iOS 26
# needed 557 to 768. GitHub
# builds it the same way for each runtime of its images. The boot judges the runtime, so
# a cache that was not built is a warning.
build_shared_cache() {
  local status=0
  echo "iOS $listed_version: building its shared cache"
  bounded "$IOS_SIMULATOR_CACHE_LIMIT" xcrun simctl runtime dyld_shared_cache update "$listed_id" || status=$?
  [ "$status" = 0 ] || echo "::warning::ios-simulator: iOS $listed_version: its shared cache was not built (exit $status), so its first boot is slow" >&2
}

case "$mode" in
  newest)
    list_runtime ""
    if [ -z "$listed_id" ]; then
      newest_has="$(jq -r '[.runtimes[] | select(.platform == "iOS" and .isAvailable == true)]
        | sort_by(.version | split(".") | map(tonumber? // 0)) | last // empty
        | "\(.version), has: \([.supportedDeviceTypes[]?.name] | join(", "))"' <<< "$runtimes_json")"
      [ -z "$newest_has" ] || die "no iOS runtime of this machine has the phone '$model'; the newest, iOS $newest_has"
      die "no iOS runtime is available on this machine"
    fi
    min_sdk="$(awk -F'\t' -v v="$listed_version" '$0 !~ /^#/ && NF >= 6 && ($1 "") == (v "") { print $6; exit }' "$table")"
    [ -n "$min_sdk" ] || min_sdk="$(cut -d. -f1,2 <<< "$listed_version")"
    developer_dir="$(select_xcode "$listed_version" "$min_sdk")" || exit 1
    export DEVELOPER_DIR="$developer_dir"
    ;;
  *) list_runtime "$runtime" ;;
esac

if [ -n "$listed_id" ]; then
  echo "iOS $listed_version: runtime already listed"
else
  case "$mode" in
    package) install_package ;;
    download) download_runtime ;;
  esac
  list_runtime "$runtime"
  if [ -z "$listed_id" ]; then
    # The plain list names a runtime that is there and not usable, with the
    # reason; the question above only sees the usable ones.
    echo "what the machine lists after the install:"
    all="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list runtimes 2>&1 || true)"
    echo "$all"
    said="$(grep -F "iOS $runtime" <<< "$all" | tr '\n' ' ' || true)"
    die "iOS $runtime is not listed as available after the install; the machine says: ${said:-nothing of that version}"
  fi
  echo "iOS $listed_version: runtime installed"
  build_shared_cache
fi

# The device of an earlier run is reused.
name="ci-$listed_version"
devices="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl list devices -j)" || die "xcrun simctl list devices -j failed"
udid="$(jq -r --arg id "$listed_id" --arg name "$name" \
  '.devices[$id] // [] | map(select(.name == $name)) | first // empty | .udid' <<< "$devices")"
if [ -n "$udid" ]; then
  echo "device $name: $udid (already there)"
else
  if ! udid="$(bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl create "$name" "$model" "$listed_id")"; then
    echo "::error::ios-simulator: no device '$model' on iOS $listed_version. Device types of this runtime:" >&2
    jq -r --arg id "$listed_id" '.runtimes[] | select(.identifier == $id) | .supportedDeviceTypes[].name' <<< "$runtimes_json" >&2 || true
    exit 1
  fi
  echo "device $name: $udid (created, $model)"
  # An iOS 27 device gets its daemons written off before it ever boots.
  if [[ "$listed_version" == 27 || "$listed_version" == 27.* ]]; then
    bash "$here/quiet_simulator.sh" "$udid" || die "the daemons of quiet_services.txt were not written off"
  fi
fi

write_result udid "$udid"
write_result runtime "$runtime"
write_result version "$listed_version"
write_result build "$listed_build"
write_result developer_dir "$developer_dir"

# The Xcode chosen above is the row's Xcode: every later xcrun (bootstatus,
# Flutter's doctor and build, phone_browser.sh's simctl openurl) must use it,
# not the image's default Xcode.
if [ -n "${GITHUB_ENV:-}" ]; then
  printf 'DEVELOPER_DIR=%s\n' "$developer_dir" >> "$GITHUB_ENV"
fi
