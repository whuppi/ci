#!/usr/bin/env bash
# Tests: install_runtime.sh ios_simulator_limits.sh xcode_select.sh
# Proves install_runtime.sh offline. Nothing is downloaded, mounted or
# installed: stubs stand in for xcrun, xcodebuild, hdiutil, pkgutil, installer,
# the download script and the command that runs as root, and every call is
# logged. Covers:
#   modes      newest and a listed version use the listed runtime and download
#              nothing; a 26.0 asked for answers a listed 26.0.1; a version of
#              major 16 or later that is not listed is fetched by Apple's
#              command after the simulator service is started, and must be
#              listed afterwards
#   download   the retry after "Unable to connect to simulator", once and only
#              for that; the newest Xcode is asked first, for the variant of this Mac when it
#              knows the option, and the next lower one when it does not
#              know the option or lacks the version; any other refusal by Apple's
#              command is printed, first and last lines, and not retried;
#              a runtime still not listed after the download is an error
#   package    15.5: fetch, attach, expand, detach, flatten, install, then the
#              device; the PackageInfo that reaches the installer has the
#              install location; a listed runtime is neither fetched nor mounted
#   refusals   every input that is not accepted, before any command runs; an
#              empty model; a failed fetch, before the mount
#   cleanup    a failed expand still detaches; the work folder is gone after
#              every run
#   device     created once and reused; an unknown model lists the runtime's
#              device types and creates nothing
#   limit      a mount, a download or a short command that never ends is ended
#              when its limit runs out
#   result     the udid, runtime and version lines of RESULT_FILE, and the
#              chosen DEVELOPER_DIR in GITHUB_ENV for every later row step
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
script="$here/install_runtime.sh"
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/tmp"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -------------------------------------------------------------
# State lives in $STATE (a folder per case): `calls` is the log, `runtimes.json`
# is what `simctl list runtimes -j` prints (the download and the installer
# replace it with `after.json` when that exists), `devices.tsv` holds the
# devices as runtime id, name, udid.

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "xcrun $*" >> "$STATE/calls"
echo "devenv ${DEVELOPER_DIR:-unset}" >> "$STATE/devenv"
if [ "${XCRUN_HANG:-}" = 1 ] && [ "$1 $2 $3 ${4:-}" = "simctl list runtimes -j" ]; then sleep 30; fi
if [ "$1 $2 $3" = "simctl list runtimes" ]; then
  if [ "${4:-}" = "-j" ]; then cat "$STATE/runtimes.json"; else echo "== Runtimes =="; fi
elif [ "$1 $2 $3 ${4:-}" = "simctl list devices -j" ]; then
  jq -R -s '{devices: (split("\n") | map(select(length > 0) | split("\t")) | group_by(.[0])
    | map({key: .[0][0], value: map({name: .[1], udid: .[2]})}) | from_entries)}' "$STATE/devices.tsv"
elif [ "$1 $2" = "simctl create" ]; then
  case "$4" in
    "iPhone 8" | "iPhone 13" | "iPhone 14" | "iPhone 15" | "iPhone 16") ;;
    *) echo "Invalid device type: $4" >&2; exit 1 ;;
  esac
  udid="AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
  printf '%s\t%s\t%s\n' "$5" "$3" "$udid" >> "$STATE/devices.tsv"
  echo "$udid"
elif [ "$1 $2 $3 $4" = "simctl runtime dyld_shared_cache update" ]; then
  [ -z "${CACHE_HANG:-}" ] || exec sleep 30
  [ -z "${CACHE_FAIL:-}" ] || { echo "Invalid runtime: $5"; exit 145; }
  echo "dyld shared cache is usable"
else
  echo "unexpected xcrun call: $*" >&2
  exit 1
fi
STUB

cat > "$dir/bin/xcodebuild" <<'STUB'
#!/usr/bin/env bash
folder="$(basename "$(dirname "$(dirname "${DEVELOPER_DIR:-}")")")"
case "$1" in
  -showsdks)
    echo "xcode-sdks ${DEVELOPER_DIR:-}" >> "$STATE/calls"
    sdk="$(awk -F'\t' -v f="$folder" '$1 == f { print $3 }' "$STATE/xcodes.tsv")"
    [ -n "$sdk" ] || { echo "unknown Xcode $folder" >&2; exit 1; }
    echo "iOS Simulator SDKs:"
    echo "    Simulator - iOS $sdk -sdk iphonesimulator$sdk"
    exit 0 ;;
  -version)
    echo "xcode-version ${DEVELOPER_DIR:-}" >> "$STATE/calls"
    ver="$(awk -F'\t' -v f="$folder" '$1 == f { print $2 }' "$STATE/xcodes.tsv")"
    [ -n "$ver" ] || { echo "unknown Xcode $folder" >&2; exit 1; }
    echo "Xcode $ver"
    echo "Build version TEST"
    exit 0 ;;
  -help)
    label="${folder#Xcode_}"
    echo "       xcodebuild -downloadPlatform <iOS|watchOS> [-exportPath <path> -buildVersion <version>]"
    case " ${XCB_VARIANT:-} " in *" ${label%.app} "*) echo "       ... -architectureVariant <universal|arm64>" ;; esac
    exit 0 ;;
esac
echo "xcodebuild $*" >> "$STATE/calls"
echo "download-by $folder" >> "$STATE/devenv"
n="$(grep -c '^xcodebuild ' "$STATE/calls")"
label="${folder#Xcode_}"; label="${label%.app}"
# What an Xcode that lacks the option says: the reason first, then pages of help.
unknown_option() {
  echo "xcodebuild: error: invalid option '-buildVersion'"
  for i in $(seq 1 90); do echo "    -help-line-$i"; done
  exit 64
}
not_there() { echo "Finding content..."; echo "iOS 17.5 is not available for download."; exit 70; }
case " ${XCB_UNKNOWN:-} " in *" $label "*) unknown_option ;; esac
case " ${XCB_NOT_THERE:-} " in *" $label "*) not_there ;; esac
case " $* " in
  *" -architectureVariant "*) case " ${XCB_NOT_AS_VARIANT:-} " in *" $label "*) not_there ;; esac ;;
  *) case " ${XCB_NOT_PLAIN:-} " in *" $label "*) not_there ;; esac ;;
esac
download() {
  echo "Downloading iOS Simulator: 10%"
  echo "Downloading iOS Simulator: 100%"
  if [ -e "$STATE/after.json" ]; then cp "$STATE/after.json" "$STATE/runtimes.json"; fi
  exit 0
}
unable() { echo "Finding content..."; echo "Unable to connect to simulator."; exit 70; }
catalog() { echo "Finding content..."; echo "Error: Failed fetching catalog for assetType (com.apple.MobileAsset.iOSSimulatorRuntime)"; exit 70; }
case "${XCB_MODE:-ok}" in
  ok) download ;;
  unable_once) if [ "$n" = 1 ]; then unable; else download; fi ;;
  unable_always) unable ;;
  catalog_once) if [ "$n" = 1 ]; then catalog; else download; fi ;;
  catalog_always) catalog ;;
  refused) echo "Finding content..."; echo "No needed downloadables found for 99.9"; exit 1 ;;
  other70) echo "xcodebuild: error: something else broke"; exit 70 ;;
  hang) echo "$$" > "$STATE/hung.pid"; exec sleep 30 ;;
esac
STUB

cat > "$dir/bin/hdiutil" <<'STUB'
#!/usr/bin/env bash
echo "hdiutil $*" >> "$STATE/calls"
case "$1" in
  attach)
    if [ -n "${HANG_ATTACH:-}" ]; then echo "$$" > "$STATE/hung.pid"; exec sleep 30; fi
    prev=""
    for a in "$@"; do [ "$prev" = -mountpoint ] && mkdir -p "$a" && : > "$a/Runtime.pkg"; prev="$a"; done ;;
  detach) ;;
esac
STUB

cat > "$dir/bin/pkgutil" <<'STUB'
#!/usr/bin/env bash
echo "pkgutil $*" >> "$STATE/calls"
case "$1" in
  --expand)
    [ -z "${EXPAND_FAILS:-}" ] || exit 1
    mkdir -p "$3"
    echo '<pkg-info format-version="2" identifier="com.apple.pkg.iPhoneSimulatorSDK15_5">' > "$3/PackageInfo" ;;
  --flatten) cp "$2/PackageInfo" "$3" ;;
esac
STUB

cat > "$dir/bin/installer" <<'STUB'
#!/usr/bin/env bash
echo "installer $*" >> "$STATE/calls"
echo "devenv ${DEVELOPER_DIR:-unset}" >> "$STATE/devenv"
cp "$2" "$STATE/installed-package"
if [ -e "$STATE/after.json" ]; then cp "$STATE/after.json" "$STATE/runtimes.json"; fi
STUB

cat > "$dir/bin/asroot" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$STATE/calls"
exec "$@"
STUB

cat > "$dir/bin/fetch" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$STATE/calls"
[ -z "${FETCH_FAILS:-}" ] || exit 1
echo "disk image" > "$3"
STUB
cat > "$dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >> "$STATE/calls"
printf '200'
STUB

cat > "$dir/bin/dscacheutil" <<'STUB'
#!/usr/bin/env bash
echo "dscacheutil $*" >> "$STATE/calls"
printf 'name: %s\nip_address: 192.0.2.1\n' "$5"
STUB
chmod +x "$dir/bin"/*

# json <versions>: the runtimes JSON for versions such as "17.5 26.0.1"; a
# version with ! after it is unavailable. A tvOS 99.0 is always there.
json() {
  printf '%s\n' $1 | jq -R -s '
    def rt($v; $plat; $avail): {
      identifier: ("com.apple.CoreSimulator.SimRuntime.\($plat)-" + ($v | gsub("\\."; "-"))),
      version: $v, platform: $plat, isAvailable: $avail,
      supportedDeviceTypes: [{name: "iPhone 8"}, {name: "iPhone 13"}, {name: "iPhone 14"}, {name: "iPhone 15"}, {name: "iPhone 16"}]};
    {runtimes: ([split("\n")[] | select(length > 0)
      | if endswith("!") then rt(.[:-1]; "iOS"; false) else rt(.; "iOS"; true) end] + [rt("99.0"; "tvOS"; true)])}'
}

# prep <state-name> <runtimes> [<runtimes after the download or install>]
prep() {
  local s="$dir/state-$1"
  mkdir -p "$s" "$s/xcodes"
  : > "$s/devices.tsv"
  json "$2" > "$s/runtimes.json"
  if [ -n "${3:-}" ]; then json "$3" > "$s/after.json"; fi
  # The image's Xcode folders and their simulator SDKs; selection reads them.
  cat > "$s/xcodes.tsv" <<'XCODES'
Xcode_16.0.app	16.0	18.0
Xcode_16.4.app	16.4	18.5
Xcode_26.0.app	26.0	26.0
Xcode_26.3.app	26.3	26.2
Xcode_26.4.1.app	26.4.1	26.4
Xcode_26.5.app	26.5	26.5
Xcode_26.6.app	26.6	26.5
XCODES
  while IFS=$'\t' read -r folder _; do
    mkdir -p "$s/xcodes/$folder/Contents/Developer"
  done < "$s/xcodes.tsv"
}

# run <state-name> [VAR=value ...]: runs the script in the state folder with the
# stubs first on the path; sets $status and $STATE.
run() {
  STATE="$dir/state-$1"
  shift
  : > "$STATE/calls"
  : > "$STATE/devenv"
  : > "$STATE/result"
  : > "$STATE/env"
  status=0
  env STATE="$STATE" PATH="$dir/bin:$PATH" RESULT_FILE="$STATE/result" GITHUB_ENV="$STATE/env" \
    IOS_SIMULATOR_AS_ROOT="$dir/bin/asroot" IOS_SIMULATOR_FETCH="$dir/bin/fetch" \
    IOS_SIMULATOR_XCODE_ROOT="$STATE/xcodes" \
    IOS_SIMULATOR_STORE_ROOT="$STATE/stores" \
    IOS_SIMULATOR_TMP="$dir/tmp" INPUTS_RUNTIME=15.5 INPUTS_MODEL='iPhone 13' "$@" \
    bash "$script" > "$STATE/out" 2> "$STATE/err" || status=$?
}

# nth <text>: the line of the first call that has the text; with a leading =, of
# the first call that is exactly the text.
nth() {
  case "$1" in
    =*) grep -n -x -F -- "${1#=}" "$STATE/calls" | sed -n 1p | cut -d: -f1 || true ;;
    *) grep -n -F -- "$1" "$STATE/calls" | sed -n 1p | cut -d: -f1 || true ;;
  esac
}
count() { grep -c -F -- "$1" "$STATE/calls" || true; }
leftovers() { find "$dir/tmp" -mindepth 1 | wc -l | tr -d ' '; }
order() {
  local prev=0 n step
  for step in "$@"; do
    n="$(nth "$step")"
    [ -n "$n" ] || fail "no call '$step': $(cat "$STATE/calls")"
    [ "$n" -gt "$prev" ] || fail "'$step' ran out of order: $(cat "$STATE/calls")"
    prev="$n"
  done
}
build_has() { grep -F -x -- "build=$1" "$STATE/result" > /dev/null || fail "no result line 'build=$1': $(cat "$STATE/result")"; }
result_has() { grep -F -x -- "$1" "$STATE/result" > /dev/null || fail "no result line '$1': $(cat "$STATE/result")"; }
env_has() { grep -F -x -- "$1" "$STATE/env" > /dev/null || fail "no GITHUB_ENV line '$1': $(cat "$STATE/env")"; }
nothing_fetched() {
  [ "$(count xcodebuild)" = 0 ] && [ "$(count 'fetch ')" = 0 ] && [ "$(count hdiutil)" = 0 ] && [ "$(count installer)" = 0 ] \
    || fail "$1 fetched or installed something: $(cat "$STATE/calls")"
}
ok_run() { [ "$status" = 0 ] || { cat "$STATE/err" >&2; fail "$1 exited $status"; }; }

# --- newest and a listed version: nothing is downloaded --------------------

prep newest "17.5 18.6 26.0.1 27.0!"
run newest INPUTS_RUNTIME=newest INPUTS_MODEL='iPhone 16'
ok_run "newest"
nothing_fetched "newest"
order "xcrun simctl list runtimes -j" "xcrun simctl list devices -j" "xcrun simctl create ci-26.0.1 iPhone 16 com.apple.CoreSimulator.SimRuntime.iOS-26-0-1"
result_has "udid=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
result_has "runtime=newest"
result_has "version=26.0.1"
result_has "developer_dir=$STATE/xcodes/Xcode_26.0.app/Contents/Developer"
env_has "DEVELOPER_DIR=$STATE/xcodes/Xcode_26.0.app/Contents/Developer"
ok "newest picks the newest available iOS runtime (not tvOS, not an unavailable 27.0), downloads nothing, and names the device by the version simctl reports"

prep listed "17.5 18.6 26.0.1"
run listed INPUTS_RUNTIME=18.6 INPUTS_MODEL='iPhone 16'
ok_run "a listed version"
nothing_fetched "a listed version"
order "xcrun simctl create ci-18.6 iPhone 16 com.apple.CoreSimulator.SimRuntime.iOS-18-6"
result_has "version=18.6"
run listed INPUTS_RUNTIME=26.0 INPUTS_MODEL='iPhone 16'
ok_run "26.0 against a listed 26.0.1"
nothing_fetched "26.0 against a listed 26.0.1"
result_has "runtime=26.0"
result_has "version=26.0.1"
ok "a listed version is used as it is, downloads nothing, and 26.0 answers a listed 26.0.1"

# --- Xcode selection --------------------------------------------------------

# Where the only Xcode's simulator SDK is older than the runtime needs, the run
# fails before any install, naming the runtime and the Xcodes found.
prep old "17.5"
rm -rf "${dir:?}/state-old/xcodes"
mkdir -p "$dir/state-old/xcodes/Xcode_16.4.app/Contents/Developer"
printf 'Xcode_16.4.app\t16.4\t18.5\n' > "$dir/state-old/xcodes.tsv"
run old INPUTS_RUNTIME=26.5 INPUTS_MODEL='iPhone 16'
[ "$status" = 1 ] || fail "an Xcode whose SDK is older than the runtime exited $status, expected 1"
grep -F "26.5" "$STATE/err" > /dev/null || fail "the runtime is not named: $(cat "$STATE/err")"
grep -F "Xcode_16.4.app" "$STATE/err" > /dev/null || fail "the Xcodes found are not named: $(cat "$STATE/err")"
grep -F "18.5" "$STATE/err" > /dev/null || fail "the SDK found is not named: $(cat "$STATE/err")"
[ "$(count 'xcodebuild -downloadPlatform')" = 0 ] && [ "$(count 'fetch ')" = 0 ] \
  && [ "$(count hdiutil)" = 0 ] && [ "$(count installer)" = 0 ] \
  || fail "a runtime with no covering Xcode was installed: $(cat "$STATE/calls")"
grep -F "developer_dir=" "$STATE/result" > /dev/null && fail "a failed selection wrote a developer_dir"
[ ! -s "$STATE/env" ] || fail "a failed selection wrote GITHUB_ENV: $(cat "$STATE/env")"
ok "no Xcode whose simulator SDK covers the runtime fails before any install, naming the runtime and the Xcodes found"

# The Xcode chosen for a runtime is the one whose simulator SDK is the closest
# SDK that covers it; DEVELOPER_DIR is set for the install and the commands
# that follow, and the result names it.
prep select "17.5 18.6"
run select INPUTS_RUNTIME=18.6 INPUTS_MODEL='iPhone 16'
ok_run "a selected Xcode"
result_has "developer_dir=$STATE/xcodes/Xcode_16.4.app/Contents/Developer"
env_has "DEVELOPER_DIR=$STATE/xcodes/Xcode_16.4.app/Contents/Developer"
[ "$(grep -c -F "devenv $STATE/xcodes/Xcode_16.4.app/Contents/Developer" "$STATE/devenv")" -ge 2 ] \
  || fail "the selected Xcode was not set in DEVELOPER_DIR for the install and the device: $(cat "$STATE/devenv")"
ok "a runtime gets the Xcode whose simulator SDK covers it, DEVELOPER_DIR reaches the install, the device and every later step"

# The version of one Xcode neither leaks into the next nor changes a tie: a
# higher SDK seen first, then a lower SDK, then a tie on that lower SDK whose
# newer Xcode must win.
prep tie "17.5 26.4"
rm -rf "${dir:?}/state-tie/xcodes"
cat > "$dir/state-tie/xcodes.tsv" <<'XCODES'
Xcode_01.app	26.5	26.5
Xcode_02.app	26.1	26.4
Xcode_03.app	26.4	26.4
XCODES
while IFS=$'\t' read -r folder _; do
  mkdir -p "$dir/state-tie/xcodes/$folder/Contents/Developer"
done < "$dir/state-tie/xcodes.tsv"
run tie INPUTS_RUNTIME=26.4 INPUTS_MODEL='iPhone 16'
ok_run "Xcodes ordered so a stale version changes the tie-break"
result_has "developer_dir=$STATE/xcodes/Xcode_03.app/Contents/Developer"
ok "each Xcode's version is its own, so a later Xcode with the same SDK wins on its version"


# --- a version that is not listed: Apple's command -------------------------

prep download "18.5 26.0.1" "18.5 17.5 26.0.1"
run download INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15'
ok_run "a download"
order "=xcrun simctl list runtimes -j" "=xcrun simctl list runtimes" "xcodebuild -downloadPlatform iOS -buildVersion 17.5" "xcrun simctl list devices -j" "xcrun simctl create ci-17.5 iPhone 15 com.apple.CoreSimulator.SimRuntime.iOS-17-5"
[ "$(count 'xcrun simctl list runtimes -j')" = 2 ] || fail "the runtimes were not listed again after the download: $(cat "$STATE/calls")"
[ "$(count xcodebuild)" = 1 ] && [ "$(count 'fetch ')" = 0 ] && [ "$(count hdiutil)" = 0 ] && [ "$(count installer)" = 0 ] || fail "the download used more than Apple's command: $(cat "$STATE/calls")"
result_has "version=17.5"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind after a download"
result_has "developer_dir=$STATE/xcodes/Xcode_16.0.app/Contents/Developer"
env_has "DEVELOPER_DIR=$STATE/xcodes/Xcode_16.0.app/Contents/Developer"
asked() { grep -E '^download-by ' "$STATE/devenv" | cut -d' ' -f2 | tr '\n' ' ' | sed 's/ $//' || true; }
[ "$(asked)" = Xcode_26.6.app ] || fail "the download was not asked of the newest Xcode alone: $(asked)"
[ "$(tail -n 1 "$STATE/devenv")" = "devenv $STATE/xcodes/Xcode_16.0.app/Contents/Developer" ] \
  || fail "the device was not made with the Xcode that boots it: $(cat "$STATE/devenv")"
ok "a version that is not listed is fetched by Apple's command of the newest Xcode after the service is started, listed afterwards, and the device and the row keep the Xcode that covers it"

# The newest Xcode first, by number and not by letter, and the next lower one only for
# an Xcode that does not know the option or does not have the version.
prep lower "18.5 26.0.1" "18.5 17.5 26.0.1"
mkdir -p "$dir/state-lower/xcodes/Xcode_26.10.app/Contents/Developer"
printf 'Xcode_26.10.app\t26.10\t26.5\n' >> "$dir/state-lower/xcodes.tsv"
run lower INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15' XCB_UNKNOWN='26.10' XCB_NOT_THERE='26.6 26.5'
ok_run "a download that three Xcodes refuse"
[ "$(asked)" = "Xcode_26.10.app Xcode_26.6.app Xcode_26.5.app Xcode_26.4.1.app" ] || fail "the Xcodes were not asked from the newest down to the one that has it: $(asked)"
result_has "developer_dir=$STATE/xcodes/Xcode_16.0.app/Contents/Developer"
grep -F "Xcode_26.4.1.app" "$STATE/out" > /dev/null || fail "the Xcode that downloaded is not named: $(cat "$STATE/out")"
ok "an Xcode that does not know the option or lacks the version is followed by the next lower one"

# An Xcode whose help names the option is asked for the variant of this Mac first.
case "$(uname -m)" in arm64) variant=arm64 ;; *) variant=universal ;; esac
prep variant "18.5" "18.5 17.5"
run variant INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15' XCB_VARIANT='26.6 26.5' XCB_NOT_PLAIN='26.6 26.5'
ok_run "a runtime that is only there as a variant"
[ "$(count 'xcodebuild -downloadPlatform')" = 1 ] && [ -n "$(nth "=xcodebuild -downloadPlatform iOS -buildVersion 17.5 -architectureVariant $variant")" ] || fail "the newest Xcode was not asked for the variant alone: $(cat "$STATE/calls")"
prep plain "18.5" "18.5 17.5"
run plain INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15' XCB_VARIANT='26.6 26.5' XCB_NOT_AS_VARIANT='26.6 26.5'
ok_run "a runtime that has no variant"
[ "$(asked)" = "Xcode_26.6.app Xcode_26.6.app" ] || fail "the same Xcode was not asked without the variant: $(asked)"
[ -n "$(nth "=xcodebuild -downloadPlatform iOS -buildVersion 17.5")" ] || fail "no question without the variant: $(cat "$STATE/calls")"
ok "an Xcode that knows -architectureVariant is asked for this Mac's variant, then without it, before the next Xcode"

# A fetched runtime has no shared cache, and its first boot would be the slow one.
[ "$(count 'simctl runtime dyld_shared_cache update')" = 1 ] || fail "the cache was not built once: $(cat "$STATE/calls")"
order "xcodebuild -downloadPlatform" "xcrun simctl runtime dyld_shared_cache update com.apple.CoreSimulator.SimRuntime.iOS-17-5" "xcrun simctl create ci-17.5"
prep nocache "18.5" "18.5 17.5"
run nocache INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15' CACHE_FAIL=1
ok_run "a cache that cannot be built"
grep -F "::warning::ios-simulator: iOS 17.5: its shared cache was not built (exit 145)" "$STATE/err" > /dev/null || fail "no warning for the cache: $(cat "$STATE/err")"
prep hungcache "18.5" "18.5 17.5"
run hungcache INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15' CACHE_HANG=1 IOS_SIMULATOR_CACHE_LIMIT=0.5
ok_run "a cache that never ends"
grep -F "its shared cache was not built (exit 124)" "$STATE/err" > /dev/null || fail "no warning for the cache that never ended: $(cat "$STATE/err")"
prep cached "18.5 17.5"
run cached INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15'
[ "$(count 'dyld_shared_cache')" = 0 ] || fail "a runtime of the image had its cache built"
ok "a fetched runtime gets its shared cache before the device is made; one that cannot be built is a warning"

all='16.0 16.4 26.0 26.3 26.4.1 26.5 26.6'
prep nobody "18.5"
run nobody INPUTS_RUNTIME=17.5 INPUTS_MODEL='iPhone 15' XCB_NOT_THERE="${all#16.0 }" XCB_UNKNOWN=16.0
[ "$status" = 1 ] || fail "a version that no Xcode has exited $status, expected 1"
[ "$(count 'xcodebuild -downloadPlatform')" = 7 ] || fail "not every Xcode was asked once: $(asked)"
for said in "invalid option '-buildVersion'" "help-line-90" "is not available for download" "Xcode_16.0.app" "Xcode_26.6.app" "no Xcode of this machine"; do
  grep -F -- "$said" "$STATE/err" > /dev/null || fail "'$said' is not said: $(cat "$STATE/err")"
done
grep -F "help-line-45" "$STATE/err" > /dev/null && fail "the middle of a long answer is printed"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind when no Xcode has the version"
ok "when no Xcode has the version, each one's answer is printed with its first and last lines, and the error says that all were asked"

prep retry "18.5" "18.5 16.4"
run retry INPUTS_RUNTIME=16.4 INPUTS_MODEL='iPhone 14' XCB_MODE=unable_once
ok_run "a download that first cannot reach the simulator"
[ "$(count xcodebuild)" = 2 ] && [ "$(count 'xcrun simctl list runtimes')" -ge 3 ] || fail "no second try after the service text: $(cat "$STATE/calls")"
order "xcodebuild -downloadPlatform iOS -buildVersion 16.4" "xcrun simctl list devices -j"
n1="$(grep -n '^xcodebuild ' "$STATE/calls" | sed -n 1p | cut -d: -f1)"
n2="$(grep -n '^xcodebuild ' "$STATE/calls" | sed -n 2p | cut -d: -f1)"
[ "$(sed -n "$((n1 + 1)),$((n2 - 1))p" "$STATE/calls" | grep -c -F 'xcrun simctl list runtimes')" -ge 1 ] || fail "no list between the two tries: $(cat "$STATE/calls")"
result_has "version=16.4"
ok "exit 70 with 'Unable to connect to simulator' is tried once more after another list"

prep retry2 "18.5" "18.5 16.4"
run retry2 INPUTS_RUNTIME=16.4 INPUTS_MODEL='iPhone 14' XCB_MODE=unable_always
[ "$status" = 1 ] || fail "a download that never connects exited $status, expected 1"
[ "$(count xcodebuild)" = 2 ] || fail "the second try was not the last: $(cat "$STATE/calls")"
grep -F "Unable to connect to simulator" "$STATE/err" > /dev/null || fail "the command's output is not printed: $(cat "$STATE/err")"
[ "$(count 'xcrun simctl create')" = 0 ] || fail "a device was made after a failed download"
ok "a service that stays down is tried twice, then reported with the command's own output"

prep catalog "18.5" "18.5 16.4"
run catalog INPUTS_RUNTIME=16.4 INPUTS_MODEL='iPhone 14' XCB_MODE=catalog_once IOS_SIMULATOR_CATALOG_PAUSES='0 0 0' IOS_SIMULATOR_HOST_LIMIT=10
ok_run "a catalog that is reached at the second question"
[ "$(count xcodebuild)" = 2 ] || fail "not asked exactly twice: $(cat "$STATE/calls")"
grep -F "iOS 16.4: mesu.apple.com resolves to 192.0.2.1 ; a request answers: 200" "$STATE/out" > /dev/null || fail "what Apple's host answered is not said: $(cat "$STATE/out")"
grep -F "Apple's catalog of runtimes was not reached; asking again in 0 seconds" "$STATE/out" > /dev/null || fail "the wait is not said: $(cat "$STATE/out")"
result_has "version=16.4"
prep catalog2 "18.5" "18.5 16.4"
run catalog2 INPUTS_RUNTIME=16.4 INPUTS_MODEL='iPhone 14' XCB_MODE=catalog_always IOS_SIMULATOR_CATALOG_PAUSES='0 0 0'
[ "$status" = 1 ] || fail "a catalog that is never reached exited $status, expected 1"
[ "$(count xcodebuild)" = 4 ] || fail "not one question and one after each pause: $(cat "$STATE/calls")"
grep -F "failed (exit 70)" "$STATE/err" > /dev/null || fail "the exit status is not named: $(cat "$STATE/err")"
[ "$(count 'xcrun simctl create')" = 0 ] || fail "a device was made after a failed download"
ok "a catalog that is not reached is asked again after each pause, with what Apple's hosts answer, and then fails"

prep refused "18.5" "18.5 17.5"
run refused INPUTS_RUNTIME=17.5 XCB_MODE=refused
[ "$status" = 1 ] || fail "a refused download exited $status, expected 1"
[ "$(count xcodebuild)" = 1 ] || fail "a refusal was tried again: $(cat "$STATE/calls")"
grep -F "No needed downloadables found for 99.9" "$STATE/err" > /dev/null || fail "Apple's words are not printed: $(cat "$STATE/err")"
grep -F "failed (exit 1)" "$STATE/err" > /dev/null || fail "the exit status is not named: $(cat "$STATE/err")"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind after a refusal"
prep other70 "18.5" "18.5 17.5"
run other70 INPUTS_RUNTIME=17.5 XCB_MODE=other70
[ "$status" = 1 ] && [ "$(count xcodebuild)" = 1 ] || fail "an exit 70 without the service text was tried again or passed: $(cat "$STATE/calls")"
grep -F "something else broke" "$STATE/err" > /dev/null || fail "the command's output is not printed: $(cat "$STATE/err")"
ok "a refusal by Apple's command is printed with its own words and not tried again, also exit 70 without the service text"

prep unlisted "18.5"
run unlisted INPUTS_RUNTIME=17.5
[ "$status" = 1 ] || fail "a runtime still missing after the download exited $status, expected 1"
grep -F "iOS 17.5 is not listed as available after the install" "$STATE/err" > /dev/null || fail "no message for a missing runtime: $(cat "$STATE/err")"
[ "$(count 'xcrun simctl create')" = 0 ] || fail "a device was made on a runtime that is not listed"
ok "a download that leaves the runtime unlisted is an error and makes no device"

# --- the command limit: a listing that never ends is ended -----------------

prep hang "17.5"
run hang XCRUN_HANG=1 IOS_SIMULATOR_COMMAND_LIMIT=0.2 INPUTS_RUNTIME=newest INPUTS_MODEL='iPhone 16'
[ "$status" = 1 ] || fail "a listing that never ended exited $status, expected 1"
grep -F "did not end in 0.2 seconds" "$STATE/err" > /dev/null || fail "the listing that was ended is not named: $(cat "$STATE/err")"
[ "$(count 'xcrun simctl create')" = 0 ] || fail "a device was made after a listing that never ended"
ok "a short command that never ends is ended at IOS_SIMULATOR_COMMAND_LIMIT, named, and makes no device"

# --- the 15.5 package -------------------------------------------------------

prep fresh "17.5" "17.5 15.5"
run fresh
ok_run "a fresh package install"
order "fetch $IOS_RUNTIME_15_5_URL $IOS_RUNTIME_15_5_SHA256" "hdiutil attach" "pkgutil --expand" "hdiutil detach" "pkgutil --flatten" "root installer -pkg" "xcrun simctl create ci-15.5 iPhone 13"
[ "$(count xcodebuild)" = 0 ] || fail "the 15.5 package went through xcodebuild"
ok "fetch, attach, expand, detach, flatten, install and the device, in that order, with the pinned address and hash"

grep -F -- "-target /" "$STATE/calls" > /dev/null || fail "installer has no -target /"
grep -F 'install-location="/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 15.5.simruntime"' "$STATE/installed-package" > /dev/null \
  || fail "the installed package's PackageInfo has no install location: $(cat "$STATE/installed-package")"
[ "$(grep -c -F '<pkg-info install-location=' "$STATE/installed-package")" = 1 ] || fail "the install location is not on the pkg-info line: $(cat "$STATE/installed-package")"
ok "the PackageInfo that reaches the installer carries the install location"

[ "$(count 'xcrun simctl create')" = 1 ] || fail "the device was not created once"
result_has "udid=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
result_has "runtime=15.5"
result_has "version=15.5"
result_has "developer_dir=$STATE/xcodes/Xcode_16.0.app/Contents/Developer"
env_has "DEVELOPER_DIR=$STATE/xcodes/Xcode_16.0.app/Contents/Developer"
grep -F -x "devenv $STATE/xcodes/Xcode_16.0.app/Contents/Developer" "$STATE/devenv" > /dev/null \
  || fail "the package install ran without the selected Xcode: $(cat "$STATE/devenv")"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind: $(find "$dir/tmp")"
ok "the result file has the udid, the runtime and the version, and nothing is left in the temp folder"

run fresh
ok_run "a second run"
nothing_fetched "an installed runtime"
[ "$(count 'xcrun simctl create')" = 0 ] || fail "the device was created again"
result_has "udid=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
ok "an installed runtime skips the fetch and the install, and the device is created once and reused"

prep unavailable "17.5 15.5!" "17.5 15.5"
run unavailable
ok_run "a run with an unavailable runtime"
[ "$(count 'fetch ')" = 1 ] || fail "a runtime marked unavailable was not installed again: $(cat "$STATE/calls")"
ok "a runtime marked unavailable counts as not installed"

# --- two runtimes of one version -------------------------------------------

# The one listed last is for one phone alone, as an image's second 27.2 is.
prep twin "26.5"
jq -n 'def rt($suffix; $build; $types): {identifier: ("com.apple.CoreSimulator.SimRuntime.iOS-26-5" + $suffix),
    version: "26.5", buildversion: $build, platform: "iOS", isAvailable: true, supportedDeviceTypes: ($types | map({name: .}))};
  {runtimes: [rt(""; "23F1"; ["iPhone 15", "iPhone 16"]), rt("-iPhone19-4"; "23F2"; ["iPhone Duo"])]}' \
  > "$dir/state-twin/runtimes.json"
run twin INPUTS_RUNTIME=26.5 INPUTS_MODEL='iPhone 16'
ok_run "two runtimes of one version"
[ "$(cut -f1 "$STATE/devices.tsv")" = com.apple.CoreSimulator.SimRuntime.iOS-26-5 ] \
  || fail "the device is not on the runtime that has the model: $(cat "$STATE/devices.tsv")"
grep -F -x "iOS 26.5: took build 23F1 for iPhone 16, passed over 23F2" "$STATE/out" > /dev/null \
  || fail "the choice is not said: $(cat "$STATE/out")"
build_has 23F1
ok "among runtimes of one version the one that has the model is taken, and the output names both builds"

# --- newest and a runtime made for one phone alone --------------------------

# An image lists iOS 27.1, made for iPhone Duo alone, above iOS 26.5.
one_phone() {
  jq -n '{runtimes: [
    {identifier: "com.apple.CoreSimulator.SimRuntime.iOS-26-5", version: "26.5", platform: "iOS", isAvailable: true,
     supportedDeviceTypes: [{name: "iPhone 16"}]},
    {identifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-1", version: "27.1", platform: "iOS", isAvailable: true,
     supportedDeviceTypes: [{name: "iPhone Duo"}]}]}' > "$1"
}
prep onephone "26.5"
one_phone "$dir/state-onephone/runtimes.json"
run onephone INPUTS_RUNTIME=newest INPUTS_MODEL='iPhone 16'
ok_run "newest past a runtime without the model"
[ "$(cut -f1 "$STATE/devices.tsv")" = com.apple.CoreSimulator.SimRuntime.iOS-26-5 ] \
  || fail "the device is not on the newest runtime with the model: $(cat "$STATE/devices.tsv")"
result_has "version=26.5"
grep -F -x "iOS 27.1 passed over for iOS 26.5: it has no iPhone 16, only iPhone Duo" "$STATE/out" > /dev/null \
  || fail "the passed-over runtime is not said: $(cat "$STATE/out")"
ok "newest is the newest runtime that has the model, and the log says which newer one was passed over and why"

prep nophone "26.5"
one_phone "$dir/state-nophone/runtimes.json"
run nophone INPUTS_RUNTIME=newest INPUTS_MODEL='iPhone 13'
[ "$status" = 1 ] || fail "a model no runtime has exited $status, expected 1"
grep -F "no iOS runtime of this machine has the phone 'iPhone 13'; the newest, iOS 27.1, has: iPhone Duo" "$STATE/err" > /dev/null \
  || fail "the phones of the newest runtime are not named: $(cat "$STATE/err")"
[ ! -s "$STATE/devices.tsv" ] || fail "a device was made on a runtime without the model"
ok "when no runtime has the model, newest fails and names the phones of the newest one"

# --- the daemons of an iOS 27 device ----------------------------------------

store_of() { echo "$STATE/stores/com.apple.CoreSimulator.SimDevice.AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE/disabled.plist"; }
prep quieted "26.5 27.2"
# The image's Xcode that covers iOS 27 is the xcode-27 image's.
printf 'Xcode_27.2.app\t27.2\t27.2\n' >> "$dir/state-quieted/xcodes.tsv"
mkdir -p "$dir/state-quieted/xcodes/Xcode_27.2.app/Contents/Developer"
run quieted INPUTS_RUNTIME=newest INPUTS_MODEL='iPhone 16'
ok_run "an iOS 27 device"
grep -F '<key>com.apple.apsd</key>' "$(store_of)" > /dev/null || fail "the new iOS 27 device has no store: $(cat "$STATE/out")"
prep unquieted "26.5"
run unquieted INPUTS_RUNTIME=newest INPUTS_MODEL='iPhone 16'
ok_run "an iOS 26 device"
[ ! -e "$STATE/stores" ] || fail "an iOS 26 device got a store: $(find "$STATE/stores")"
ok "a new iOS 27 device gets the daemons written off; an older one gets nothing"

# --- refusals ---------------------------------------------------------------

prep refuse "17.5"
versions="$(awk -F'\t' '$0 !~ /^#/ && NF >= 3 { printf "%s%s", sep, $1; sep = " " }' "$here/runtimes.txt")"
for bad in "" 15.1 15.3 15.5.1 14.5 16 16.3 17.1 18.3 26.0.2 27.4 28.0 17.5.1.2 1.2.3 abc latest 16. .16 16..4 -16.4 16.4-beta "15.5 16.4"; do
  run refuse INPUTS_RUNTIME="$bad"
  [ "$status" = 1 ] || fail "the runtime '$bad' exited $status, expected 1"
  [ ! -s "$STATE/calls" ] || fail "the runtime '$bad' ran commands: $(cat "$STATE/calls")"
  grep -F "accepted: newest, or a version of runtimes.txt: $versions" "$STATE/err" > /dev/null || fail "no list of the table's versions for '$bad': $(cat "$STATE/err")"
done
ok "every input that is not in the table is refused with the table's versions, before any command"

# Every version of the table passes the check of the input. That is decided before any Xcode is
# read, so this runs with none: the script goes past the check and ends there.
for v in $versions; do
  prep table "17.5"
  run table INPUTS_RUNTIME="$v" IOS_SIMULATOR_XCODE_ROOT="$dir/no-xcodes"
  grep -F "is not accepted" "$STATE/err" > /dev/null && fail "the table's own version $v is refused"
done
ok "every version of the table is accepted by the check of the input"

# A package whose sha256 is not in tool/versions.env yet is refused, not
# fetched; a listed one is used as it is.
prep pending "17.5"
printf '15.1\tpackage\tmacos-15\tiPhone 13\t15\t15.1\n' > "$dir/unpinned.txt"
run pending INPUTS_RUNTIME=15.1 IOS_SIMULATOR_TABLE="$dir/unpinned.txt"
[ "$status" = 1 ] || fail "a package without a pinned sha256 exited $status, expected 1"
grep -F "tool/versions.env pins no IOS_RUNTIME_15_1_URL and IOS_RUNTIME_15_1_SHA256" "$STATE/err" > /dev/null \
  || fail "no refusal naming the missing pin: $(cat "$STATE/err")"
[ "$(count 'fetch ')" = 0 ] && [ "$(count hdiutil)" = 0 ] && [ "$(count installer)" = 0 ] || fail "a package without a pinned sha256 was fetched: $(cat "$STATE/calls")"
prep pending2 "15.2 17.5"
run pending2 INPUTS_RUNTIME=15.2
ok_run "a listed 15.2"
nothing_fetched "a listed 15.2"
result_has "version=15.2"
ok "a package without a pinned sha256 is refused before any fetch, and a listed one is still used"

run refuse INPUTS_MODEL=
[ "$status" = 1 ] && [ ! -s "$STATE/calls" ] || fail "an empty model did not stop before any command"
ok "an empty model is refused before any command"

prep fetchfail "17.5" "17.5 15.5"
run fetchfail FETCH_FAILS=1
[ "$status" = 1 ] || fail "a failed fetch exited $status, expected 1"
[ "$(count hdiutil)" = 0 ] && [ "$(count installer)" = 0 ] || fail "a failed fetch went on: $(cat "$STATE/calls")"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind after a failed fetch"
ok "a failed fetch stops before the mount and leaves nothing behind"

# --- cleanup ----------------------------------------------------------------

prep expandfail "17.5" "17.5 15.5"
run expandfail EXPAND_FAILS=1
[ "$status" = 1 ] || fail "a failed expand exited $status, expected 1"
a="$(nth 'hdiutil attach')"
d="$(nth 'hdiutil detach')"
[ -n "$a" ] && [ -n "$d" ] && [ "$d" -gt "$a" ] || fail "the mount was not detached after a failed expand: $(cat "$STATE/calls")"
[ "$(count installer)" = 0 ] || fail "a failed expand still installed"
[ "$(leftovers)" = 0 ] || fail "the work folder is left behind after a failed expand"
ok "a failed expand still detaches the mount, installs nothing and removes the work folder"

# --- the device -------------------------------------------------------------

prep device "18.6"
printf '%s\t%s\t%s\n' "com.apple.CoreSimulator.SimRuntime.iOS-18-6" "ci-18.6" "11111111-2222-3333-4444-555555555555" > "$dir/state-device/devices.tsv"
run device INPUTS_RUNTIME=18.6 INPUTS_MODEL='iPhone 16'
ok_run "a runtime with a device"
[ "$(count 'xcrun simctl create')" = 0 ] || fail "a device that is there was created again"
result_has "udid=11111111-2222-3333-4444-555555555555"
prep device2 "18.6 17.5"
printf '%s\t%s\t%s\n' "com.apple.CoreSimulator.SimRuntime.iOS-17-5" "ci-18.6" "99999999-2222-3333-4444-555555555555" > "$dir/state-device2/devices.tsv"
run device2 INPUTS_RUNTIME=18.6 INPUTS_MODEL='iPhone 16'
ok_run "a device of the same name on another runtime"
[ "$(count 'xcrun simctl create')" = 1 ] || fail "a device of another runtime was taken for this one: $(cat "$STATE/calls")"
ok "a device is reused on its own runtime only, and created once"

prep badmodel "18.6"
run badmodel INPUTS_RUNTIME=18.6 INPUTS_MODEL='iPhone 99'
[ "$status" = 1 ] || fail "an unknown model exited $status, expected 1"
[ ! -s "$STATE/devices.tsv" ] || fail "a device was made for an unknown model"
grep -F "iPhone 13" "$STATE/err" > /dev/null && grep -F "iPhone 8" "$STATE/err" > /dev/null || fail "the error does not list the device types: $(cat "$STATE/err")"
ok "a model the runtime does not have lists its device types and creates nothing"

# --- the time limit ---------------------------------------------------------

prep hang "17.5" "17.5 15.5"
started=$SECONDS
run hang HANG_ATTACH=1 IOS_SIMULATOR_INSTALL_LIMIT=0.3
[ "$status" = 1 ] || fail "a hung mount exited $status, expected 1"
[ $((SECONDS - started)) -lt 20 ] || fail "a hung mount was not ended by its limit"
grep -F "did not end in 0.3 seconds" "$STATE/err" > /dev/null || fail "no limit message: $(cat "$STATE/err")"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null || true; fail "the hung command is still running"; fi

prep hangdl "18.5" "18.5 17.5"
started=$SECONDS
run hangdl INPUTS_RUNTIME=17.5 XCB_MODE=hang IOS_SIMULATOR_INSTALL_LIMIT=0.3
[ "$status" = 1 ] || fail "a hung download exited $status, expected 1"
[ $((SECONDS - started)) -lt 20 ] || fail "a hung download was not ended by its limit"
grep -F "did not end in 0.3 seconds" "$STATE/err" > /dev/null || fail "no limit message for the download: $(cat "$STATE/err")"
[ "$(count xcodebuild)" = 1 ] || fail "a download that timed out was tried again"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null || true; fail "the hung download is still running"; fi
ok "a mount or a download that never ends is ended when its limit runs out, and a timeout is not tried again"

echo "install_runtime_test: all cases pass"
