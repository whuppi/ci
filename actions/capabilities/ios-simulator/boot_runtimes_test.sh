#!/usr/bin/env bash
# Tests: boot_runtimes.sh boot_lib.sh
# Proves boot_runtimes.sh offline. Nothing is downloaded, installed or booted:
# stubs stand in for xcrun, install_runtime.sh, the plist reader, the command
# that checks System Integrity Protection and the command that runs as root,
# and every call is logged. The walk itself — the group, the time limit, going
# on after a failure, the error line, the table and the exit status — belongs
# to walk_values and is proven in tool/ci/capability_lib_test.sh; what is
# proven here is what this script decides:
#   list      an empty RUNTIMES is refused; a version that is not a line of
#             the table is refused before anything runs, with the versions it
#             does hold
#   model     the install of a version gets the model of its line, spaces and
#             brackets included, and its `how` decides what removal does
#   order     one version's commands run in order, inside a group, with the
#             free disk printed
#   removal   a runtime the machine listed before is never removed (a listed
#             17.0.1 answers 17.0); one this walk fetched is: a download by its
#             disk image's id, a package by its folder, as root
#   reclaim   what an install and its first boot leave under the asset root and
#             the dyld root is removed after the delete, and an install that
#             leaves none asks the machine nothing; the other reclaim cases are
#             in reclaim_assets_test.sh
#   failure   a version that fails to install, boots on the wrong runtime or has
#             the wrong Safari still has its device and fetched runtime removed,
#             and the next version runs; the exit is 1
#   limit     a version that hangs is ended at the walk's limit and the next
#             version runs
#   boot      the first boot is waited for with bootstatus -b; a device that
#             fails to boot fails its version by name, and the walk goes on; a
#             terminal status other than Finished gets one new device of the same
#             kind, and a second one fails naming the status, progress longer than the command limit before Finished
#             passes, and one that hangs after Finished is ended at the command
#             limit naming the command
#   summary   the table of results on standard output and as markdown in the
#             step summary file named by GITHUB_STEP_SUMMARY; nothing is written
#             when it is unset
#   cleanup   the work folder is gone after every run
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/boot_runtimes.sh"
# shellcheck source=/dev/null
source "$here/../../../tool/ci/wait_lib.sh"
export BOUNDED_SUBJECT=boot_runtimes_test

dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
mkdir -p "$dir/bin" "$dir/tmp" "$dir/runtimes" "$dir/assets"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -------------------------------------------------------------
# State lives in $STATE (a folder per case): `calls` is the log, `runtimes.json`
# is what `simctl list runtimes -j` prints (the install adds the version it
# fetches), `images.json` what `simctl runtime list -j` prints, and
# `install_asset` — when it exists — makes the install leave a new asset folder
# under the asset root.

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "xcrun $*" >> "$STATE/calls"
echo "devenv ${DEVELOPER_DIR:-unset}" >> "$STATE/devenv"
case "$1 $2 $3" in
  "simctl list runtimes") cat "$STATE/runtimes.json"; exit 0 ;;
  "simctl runtime list") cat "$STATE/images.json"; exit 0 ;;
  "simctl runtime delete") exit 0 ;;
  "simctl runtime dyld_shared_cache") [ -z "${FAIL_CACHE:-}" ] || exit 1; exit 0 ;;
  "simctl list devices")
    if [ "${4:-}" != -j ]; then echo "the booted devices of the stub"; exit 0; fi
    v="$(cat "$STATE/current")"
    printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-%s":[{"udid":"OTHER","name":"iPhone 9","deviceTypeIdentifier":"other"},{"udid":"UDID-%s","name":"ci %s","deviceTypeIdentifier":"type-%s","state":"%s"}]}}\n' "${v//./-}" "$v" "$v" "$v" "${DEVICE_STATE:-Booted}"
    exit 0 ;;
esac
case "$1 $2" in
  "simctl create") echo UDID-second; exit 0 ;;
  "simctl bootstatus")
    if [ -e "$STATE/boot_terminal_fail" ] && [ "$(cat "$STATE/boot_terminal_fail")" = "$(cat "$STATE/current")" ] &&
       { [ ! -e "$STATE/second_boots" ] || [ "$3" != UDID-second ]; }; then
      echo "[2026-12-17 10:07:34 +0000] Status=0, isTerminal=NO, Elapsed=00:00."
      echo "[2026-12-17 10:13:34 +0000] Status=3, isTerminal=YES, Elapsed=06:00."
      printf '\t%s\n' "$(cat "$STATE/boot_terminal_text")"
      echo "$$" > "$STATE/hung.pid"
      sleep 5 &
      echo "$!" > "$STATE/hung_child.pid"
      wait
    fi
    if [ -e "$STATE/boot_finished_hang" ] && [ "$(cat "$STATE/boot_finished_hang")" = "$(cat "$STATE/current")" ]; then
      echo "[2026-12-17 10:18:17 +0000] Status=4294967295, isTerminal=YES, Elapsed=10:42."
      printf '\tFinished\n'
      echo "$$" > "$STATE/hung.pid"
      sleep 5 &
      echo "$!" > "$STATE/hung_child.pid"
      wait
    fi
    if [ -e "$STATE/boot_slow" ] && [ "$(cat "$STATE/boot_slow")" = "$(cat "$STATE/current")" ]; then
      echo "[2026-12-17 10:07:34 +0000] Status=2, isTerminal=NO, Elapsed=00:01."
      printf '\tWaiting on Data Migration\n'
      sleep 1
      echo "[2026-12-17 10:18:17 +0000] Status=4294967295, isTerminal=YES, Elapsed=00:05."
      printf '\tFinished\n'
      exit 0
    fi
    if [ "${STILL_BOOT:-}" = "$(cat "$STATE/current")" ] && { [ ! -e "$STATE/second_boots" ] || [ "$3" != UDID-second ]; }; then
      echo "[2026-12-17 10:07:34 +0000] Status=0, isTerminal=NO, Elapsed=00:00."
      printf '\tBooting\n\n'
      echo "[2026-12-17 10:07:40 +0000] Status=1, isTerminal=NO, Elapsed=00:06."
      printf '\tWaiting on BackBoard\n\n'
      : > "$STATE/last_said"
      echo "$$" > "$STATE/hung.pid"
      exec sleep 30
    fi
    if [ "${MOVING_BOOT:-}" = "$(cat "$STATE/current")" ]; then
      for i in 1 2 3 4 5 6 7 8; do
        echo "[2026-12-17 10:07:4$i +0000] Status=2, isTerminal=NO, Elapsed=00:0$i."
        printf '\tWaiting on Data Migration\n'
        sleep 0.4
      done
      echo "[2026-12-17 10:18:17 +0000] Status=4294967295, isTerminal=YES, Elapsed=00:09."
      printf '\tFinished\n'
      exit 0
    fi
    if [ "${HANG_BOOT:-}" = "$(cat "$STATE/current")" ]; then echo "$$" > "$STATE/hung.pid"; exec sleep 30; fi
    if [ -e "$STATE/boot_fails" ] && [ "$(cat "$STATE/boot_fails")" = "$(cat "$STATE/current")" ]; then echo "the device did not boot" >&2; exit 1; fi ;;
  "simctl shutdown") ;;
  "simctl delete") if [ "${HANG_DELETE:-}" = 1 ]; then echo "$$" > "$STATE/hung.pid"; exec sleep 30; fi ;;
  "simctl get_app_container") echo "$STATE/safari" ;;
  # The lock: locked for the first LOCKED_BOOTS boots of a device, and NO_LOCKSTATE is a
  # device that does not answer.
  "simctl spawn")
    [ -z "${NO_LOCKSTATE:-}" ] || exit 1
    boots="$(grep -c "xcrun simctl bootstatus $3 " "$STATE/calls")"
    if [ "$boots" -le "${LOCKED_BOOTS:-0}" ]; then echo "com.apple.springboard.lockstate 1"; else echo "com.apple.springboard.lockstate 0"; fi ;;
  *) echo "unexpected xcrun call: $*" >&2; exit 1 ;;
esac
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
esac
echo "unexpected xcodebuild call: $*" >&2
exit 1
STUB

cat > "$dir/bin/install" <<'STUB'
#!/usr/bin/env bash
echo "install $INPUTS_RUNTIME $INPUTS_MODEL" >> "$STATE/calls"
echo "install ${DEVELOPER_DIR:-unset}" >> "$STATE/installenv"
echo "$INPUTS_RUNTIME" > "$STATE/current"
case " ${FAIL_INSTALL:-} " in *" $INPUTS_RUNTIME "*) echo "install failed" >&2; exit 1 ;; esac
jq --arg v "$INPUTS_RUNTIME" 'if any(.runtimes[]; .version == $v) then . else .runtimes += [{identifier: ("com.apple.CoreSimulator.SimRuntime.iOS-" + ($v | gsub("\\."; "-"))), version: $v, platform: "iOS", isAvailable: true}] end' \
  "$STATE/runtimes.json" > "$STATE/runtimes.new"
mv "$STATE/runtimes.new" "$STATE/runtimes.json"
if [ -e "$STATE/install_asset" ]; then
  mkdir -p "$IOS_SIMULATOR_ASSET_ROOT/$INPUTS_RUNTIME-new.asset/AssetData"
  mkdir -p "$IOS_SIMULATOR_DYLD_ROOT/HOST-$INPUTS_RUNTIME/inc/$INPUTS_RUNTIME-rt"
fi
echo "udid=UDID-$INPUTS_RUNTIME" >> "$RESULT_FILE"
if [ -e "$STATE/device_version" ]; then v="$(cat "$STATE/device_version")"; else v="$INPUTS_RUNTIME"; fi
echo "version=$v" >> "$RESULT_FILE"
STUB

cat > "$dir/bin/plist" <<'STUB'
#!/usr/bin/env bash
echo "plist $*" >> "$STATE/calls"
if [ -e "$STATE/safari_version" ]; then cat "$STATE/safari_version"; else cut -d. -f1,2 "$STATE/current"; fi
STUB

cat > "$dir/bin/asroot" <<'STUB'
#!/usr/bin/env bash
echo "root $*" >> "$STATE/calls"
exec "$@"
STUB

cat > "$dir/bin/csrutil" <<'STUB'
#!/usr/bin/env bash
echo "csrutil $*" >> "$STATE/calls"
if [ -e "$STATE/sip" ]; then cat "$STATE/sip"; else echo "System Integrity Protection status: disabled."; fi
STUB
printf '#!/usr/bin/env bash\necho "quiet $1" >> "$STATE/calls"\n' > "$dir/bin/quiet"
# perl is the clock of bounded. The one in noisy/, for the case that puts it first on PATH,
# also says something on its error output once the boot has said its last line, as perl does
# on a runner that ignores SIGPIPE when the shell that reads the time is ended first.
mkdir "$dir/noisy"
{
  printf '#!/usr/bin/env bash\n'
  printf '[ ! -e "$STATE/last_said" ] || echo "Unable to flush stdout: Broken pipe" >&2\n'
  printf 'exec %q "$@"\n' "$(command -v perl)"
} > "$dir/noisy/perl"
chmod +x "$dir/noisy/perl"
# The page in Safari: prove_safari_page.sh has its own test.
printf '#!/usr/bin/env bash\necho "page $IOS_SIMULATOR_UDID" >> "$STATE/calls"\n[ -z "${FAIL_PAGE:-}" ]\n' > "$dir/bin/page"
cat > "$dir/bin/wait" <<'STUB'
#!/usr/bin/env bash
echo "wait $*" >> "$STATE/calls"
[ -z "${FAIL_WAIT:-}" ]
STUB
chmod +x "$dir/bin"/*

# A table in the shape runtimes.txt has: the machine-read columns line, then
# version, how, runner, model and major, tab separated.
table="$dir/runtimes.txt"
{
  echo "# a test table"
  echo "# columns: version how runner model major sdk"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 15.5 package macos-15 'iPhone 13' 15 15.5
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 16.0 download macos-15 'iPhone 14' 16 16.0
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 17.0 download macos-15 'iPhone 15' 17 17.0
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 17.0.1 download macos-15 'iPhone 15' 17 17.0
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 18.6 download macos-15 'iPhone SE (3rd generation)' 18 18.5
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 26.4 download macos-26 'iPhone 17' 26 26.4
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 27.2 download xcode-27 'iPhone 17e' 27 27.2
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' 27.1 download xcode-27 'iPhone Duo' 27 27.1 base why 27.0
} > "$table"

# prep <state-name> [<listed versions>]: a state folder; the machine lists the
# versions given. Every version of the table has a disk image with its own id.
prep() {
  local s="$dir/state-$1"
  mkdir -p "$s" "$s/xcodes"
  rm -rf "${dir:?}/assets" "${dir:?}/dyld"
  mkdir -p "$dir/assets" "$dir/dyld"
  : > "$s/calls"
  : > "$s/devenv"
  : > "$s/installenv"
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
  echo none > "$s/current"
  printf '%s\n' ${2:-} | jq -R -s '{runtimes: [split("\n")[] | select(length > 0) | {
    identifier: ("com.apple.CoreSimulator.SimRuntime.iOS-" + gsub("\\."; "-")),
    version: ., platform: "iOS", isAvailable: true}]}' > "$s/runtimes.json"
  jq -n '[("16.0", "17.0", "17.0.1", "18.6", "26.4")] | map({key: ("IMG-" + .), value: {version: .}}) | from_entries' > "$s/images.json"
}

# run <state-name> <list> [VAR=value ...]: runs the script with the stubs;
# sets $status, $STATE, $out, $err.
run() {
  STATE="$dir/state-$1"
  local list="$2"
  shift 2
  status=0
  # The outer hang guard: a case that waits for ever is ended here, and no
  # case's promise is measured by how fast the whole machine happens to be.
  bounded 20 env STATE="$STATE" PATH="$dir/bin:$PATH" \
    IOS_SIMULATOR_TABLE="$table" IOS_SIMULATOR_INSTALL="$dir/bin/install" \
    IOS_SIMULATOR_WAIT="$dir/bin/wait" IOS_SIMULATOR_QUIET="$dir/bin/quiet" IOS_SIMULATOR_PAGE="$dir/bin/page" \
    IOS_SIMULATOR_AS_ROOT="$dir/bin/asroot" IOS_SIMULATOR_RUNTIMES_DIR="$dir/runtimes" \
    IOS_SIMULATOR_ASSET_ROOT="$dir/assets" IOS_SIMULATOR_DYLD_ROOT="$dir/dyld" \
    IOS_SIMULATOR_PLISTBUDDY="$dir/bin/plist" IOS_SIMULATOR_TMP="$dir/tmp" \
    IOS_SIMULATOR_XCODE_ROOT="$STATE/xcodes" \
    IOS_SIMULATOR_HOME="$STATE/home" IOS_SIMULATOR_EVIDENCE="$STATE/results" \
    RUNTIMES="$list" "$@" \
    bash "$script" > "$STATE/out" 2> "$STATE/err" || status=$?
  out="$STATE/out"
  err="$STATE/err"
}

installed() { grep -E '^install ' "$STATE/calls" | cut -d' ' -f2 | tr '\n' ' ' | sed 's/ $//' || true; }
nth() { grep -n -x -F -- "$1" "$STATE/calls" | sed -n 1p | cut -d: -f1 || true; }
has_call() { grep -F -x -- "$1" "$STATE/calls" > /dev/null; }
leftovers() { find "$dir/tmp" -mindepth 1 | wc -l | tr -d ' '; }
want_installed() {
  local got
  got="$(installed)"
  [ "$got" = "$1" ] || { cat "$err"; fail "installed '$got', want '$1'"; }
}
want_status() { [ "$status" = "$1" ] || { cat "$err"; cat "$out" >&2; fail "exit $status, want $1"; }; }

# --- the list ---------------------------------------------------------------

prep empty
run empty ''
want_status 1 "an empty list"
grep -F "RUNTIMES names no version" "$err" > /dev/null || fail "the empty list said nothing useful: $err"
ok "an empty RUNTIMES is refused"

prep notable
run notable '99.1'
want_status 1 "a version the table lacks"
grep -F "99.1 is not a line of runtimes.txt" "$err" > /dev/null || fail "the missing line was not named: $err"
grep -F "15.5 16.0 17.0 17.0.1 18.6 26.4" "$err" > /dev/null || fail "the accepted versions were not listed: $err"
want_installed "" "a version the table lacks"
ok "a version that is not a line of the table is refused before anything runs"

# --- the order of one version, with the model of its line -------------------

mkdir -p "$dir/runtimes/iOS 15.5.simruntime"
prep ord
run ord '15.5'
want_status 0 "one fetched package version"
order=(
  "xcrun simctl list runtimes -j"
  "install 15.5 iPhone 13"
  "xcrun simctl bootstatus UDID-15.5 -b"
  "xcrun simctl shutdown UDID-15.5"
  "xcrun simctl delete UDID-15.5"
  "root rm -rf $dir/runtimes/iOS 15.5.simruntime"
)
prev=0
for step in "${order[@]}"; do
  n="$(nth "$step")"
  [ -n "$n" ] || fail "no call '$step': $(cat "$STATE/calls")"
  [ "$n" -gt "$prev" ] || fail "'$step' ran out of order: $(cat "$STATE/calls")"
  prev="$n"
done
sed -n '/simctl bootstatus/,$p' "$STATE/calls" | grep 'simctl list' > /dev/null && fail "simctl list is asked after the boot: $(cat "$STATE/calls")"
has_call "plist -c Print :CFBundleShortVersionString $dir/state-ord/safari/Info.plist" || fail "Safari's version was not read: $(cat "$STATE/calls")"
grep -F -x "devenv $STATE/xcodes/Xcode_16.0.app/Contents/Developer" "$STATE/devenv" > /dev/null || fail "bootstatus did not run with the selected Xcode: $(cat "$STATE/devenv")"
grep -F -x "install $STATE/xcodes/Xcode_16.0.app/Contents/Developer" "$STATE/installenv" > /dev/null || fail "install did not run with the selected Xcode: $(cat "$STATE/installenv")"
grep -F "Filesystem" "$out" > /dev/null || fail "the free disk is not printed: $out"
grep -F '::group::iOS 15.5' "$out" > /dev/null && grep -F '::endgroup::' "$out" > /dev/null || fail "the version has no log group: $out"
grep -E '^15\.5 +ok +[0-9]+ +[0-9]+$' "$out" > /dev/null || fail "the table row lacks the free disk: $out"
prep ord2 "16.0"
run ord2 '16.0,18.6'
has_call "install 16.0 iPhone 14" || fail "the model of the line is not passed: $(cat "$STATE/calls")"
has_call "install 18.6 iPhone SE (3rd generation)" || fail "a model with spaces and brackets is not passed whole: $(cat "$STATE/calls")"
want_status 0 "two fetched downloads"
ok "one version's commands run in order with the model of its line, inside a group, with the disk printed"

# --- the Mac is waited for after every boot ------------------------------------

# The Xcode that covers iOS 27 is the xcode-27 image's.
add_xcode_27() {
  printf 'Xcode_27.2.app\t27.2\t27.2\n' >> "$dir/state-$1/xcodes.tsv"
  mkdir -p "$dir/state-$1/xcodes/Xcode_27.2.app/Contents/Developer"
}
prep wait27 "27.2 18.6"
add_xcode_27 wait27
run wait27 '27.2,18.6'
want_status 0 "a walk of iOS 27 and 18"
for v in 27.2 18.6; do
  has_call "wait UDID-$v $v" || fail "the $v device was not waited for: $(cat "$STATE/calls")"
  [ "$(nth "xcrun simctl bootstatus UDID-$v -b")" -lt "$(nth "wait UDID-$v $v")" ] || fail "$v: the wait ran before the boot: $(cat "$STATE/calls")"
  [ "$(nth "wait UDID-$v $v")" -lt "$(nth "xcrun simctl get_app_container UDID-$v com.apple.mobilesafari")" ] || fail "$v: Safari was asked for before the wait: $(cat "$STATE/calls")"
done
prep waitfail "27.2"
add_xcode_27 waitfail
run waitfail '27.2' FAIL_WAIT=1
want_status 1 "a Mac that never answers"
ok "every version is waited for after its boot and before Safari is asked for, and a failed wait fails the version"

# --- the shared cache of a listed runtime, and the page -------------------------

prep cache "16.0"
run cache '16.0,18.6'
want_status 0 "a listed and a fetched runtime"
has_call "xcrun simctl runtime dyld_shared_cache update com.apple.CoreSimulator.SimRuntime.iOS-16-0" || fail "the listed runtime got no shared cache: $(cat "$STATE/calls")"
has_call "xcrun simctl runtime dyld_shared_cache update com.apple.CoreSimulator.SimRuntime.iOS-18-6" && fail "a fetched runtime's cache was built again: $(cat "$STATE/calls")"
[ "$(nth "xcrun simctl runtime dyld_shared_cache update com.apple.CoreSimulator.SimRuntime.iOS-16-0")" -lt "$(nth "xcrun simctl bootstatus UDID-16.0 -b")" ] ||
  fail "the cache was built after the boot: $(cat "$STATE/calls")"
for v in 16.0 18.6; do
  [ "$(nth "xcrun simctl get_app_container UDID-$v com.apple.mobilesafari")" -lt "$(nth "page UDID-$v")" ] || fail "$v: the page was not opened after the version checks: $(cat "$STATE/calls")"
done
prep cachefail "16.0"
run cachefail '16.0' FAIL_CACHE=1
want_status 1 "a shared cache that is not built"
has_call "xcrun simctl bootstatus UDID-16.0 -b" && fail "a device without its cache was booted: $(cat "$STATE/calls")"
prep pagefail
run pagefail '16.0,18.6' FAIL_PAGE=1
want_status 1 "a page that does not load"
has_call "page UDID-18.6" || fail "the version after a failed page was not walked: $(cat "$STATE/calls")"
ok "a listed runtime gets its shared cache before the boot, every version a page in Safari, and either failing fails that version"

# The image's iOS 27.1 ships Safari 27.0: its line says so.
prep safari271 "27.1"
add_xcode_27 safari271
printf 'Xcode_27.1.app\t27.1\t27.1\n' >> "$dir/state-safari271/xcodes.tsv"
mkdir -p "$dir/state-safari271/xcodes/Xcode_27.1.app/Contents/Developer"
echo 27.0 > "$dir/state-safari271/safari_version"
run safari271 '27.1'
want_status 0 "Safari 27.0 on the line that says so"
echo 27.1 > "$dir/state-safari271/safari_version"
run safari271 '27.1'
want_status 1 "another Safari than the line's"
grep -F "Safari '27.1' does not begin with 27.0" "$err" > /dev/null || fail "the line's Safari was not asked for: $(cat "$err")"
ok "a line with a safari column wants that Safari and no other"

# A walk reads the image's Xcodes once: one table of each Xcode's simulator
# SDK and version, reused by every version of the walk.
prep xconce "16.0 17.0 18.6"
run xconce '16.0,17.0,18.6'
want_status 0 "a walk of several versions"
want_installed "16.0 17.0 18.6" "a walk of several versions"
nxcodes="$(wc -l < "$STATE/xcodes.tsv" | tr -d ' ')"
[ "$(grep -c '^xcode-sdks ' "$STATE/calls")" = "$nxcodes" ] \
  || fail "xcodebuild -showsdks ran $(grep -c '^xcode-sdks ' "$STATE/calls") times for $nxcodes Xcodes in one walk: $(grep '^xcode-sdks ' "$STATE/calls")"
[ "$(grep -c '^xcode-version ' "$STATE/calls")" = "$nxcodes" ] \
  || fail "xcodebuild -version ran $(grep -c '^xcode-version ' "$STATE/calls") times for $nxcodes Xcodes in one walk: $(grep '^xcode-version ' "$STATE/calls")"
ok "a walk reads each Xcode's simulator SDK and version once and reuses the table for every version"

# --- removal ----------------------------------------------------------------

prep rm1 "15.5 16.0 17.0.1 18.6"
mkdir -p "$dir/runtimes/iOS 15.5.simruntime"
run rm1 '15.5,16.0,17.0,17.0.1,18.6'
want_status 0 "listed and fetched runtimes"
[ -d "$dir/runtimes/iOS 15.5.simruntime" ] || fail "a package runtime that was listed before was removed"
has_call "xcrun simctl runtime delete IMG-16.0" && fail "a listed download runtime was removed: $(cat "$STATE/calls")"
has_call "xcrun simctl runtime delete IMG-17.0" && fail "17.0, answered by a listed 17.0.1, was removed: $(cat "$STATE/calls")"
has_call "xcrun simctl runtime delete IMG-17.0.1" && fail "a listed 17.0.1 was removed: $(cat "$STATE/calls")"
prep rm2
run rm2 '15.5,16.0,17.0,17.0.1,18.6'
want_status 0 "fetched runtimes"
[ ! -e "$dir/runtimes/iOS 15.5.simruntime" ] || fail "a fetched package runtime was not removed"
for v in 16.0 17.0 17.0.1 18.6; do
  has_call "xcrun simctl runtime delete IMG-$v" || fail "a fetched download runtime $v was not removed by its image id: $(cat "$STATE/calls")"
done
has_call "root rm -rf $dir/runtimes/iOS 15.5.simruntime" || fail "the package runtime was not removed as root: $(cat "$STATE/calls")"
ok "a listed runtime (17.0 by a listed 17.0.1 too) is never removed; a fetched one is, a download by its image id and a package by its folder as root"

# --- reclaiming the asset a delete leaves behind ----------------------------

# nothing new under the asset root after the install: nothing is removed, the
# machine is not asked about protection, and a folder that was there stays.
prep rec1
mkdir -p "$dir/assets/AAA1.asset/AssetData"
run rec1 '18.6'
want_status 0 "a version whose install left no folder"
has_call "xcrun simctl runtime delete IMG-18.6" || fail "the runtime was not deleted: $(cat "$STATE/calls")"
if has_call "csrutil status"; then fail "the machine was asked about protection with nothing to remove"; fi
[ -d "$dir/assets/AAA1.asset" ] || fail "a folder that was there before the install was removed"
ok "a version whose install left no asset folder asks the machine nothing and removes nothing"

# a folder the install left: the delete prints nothing (Xcode 16.4), the machine
# is asked about protection, the folder goes as root, and it is gone.
prep rec2
touch "$dir/state-rec2/install_asset"
run rec2 '18.6'
want_status 0 "a version whose install left a folder"
has_call "csrutil status" || fail "the machine was not asked about protection: $(cat "$STATE/calls")"
has_call "root rm -rf $dir/assets/18.6-new.asset" || fail "the new folder was not removed as root: $(cat "$STATE/calls")"
has_call "root rm -rf $dir/dyld/HOST-18.6/inc/18.6-rt" || fail "the dyld cache folder of the first boot was not removed as root: $(cat "$STATE/calls")"
has_call "root rm -rf $dir/dyld/HOST-18.6/inc" || fail "the empty inc folder of the dyld cache was not removed: $(cat "$STATE/calls")"
has_call "root rm -rf $dir/dyld/HOST-18.6" || fail "the empty host folder of the dyld cache was not removed: $(cat "$STATE/calls")"
[ ! -e "$dir/assets/18.6-new.asset" ] || fail "the new folder is still there"
ok "a folder the install left is removed as root after the machine says protection is off, and is gone"

# --- failures ---------------------------------------------------------------

prep f1
run f1 '16.0,17.0' FAIL_INSTALL=16.0
want_status 1 "a failing install"
want_installed "16.0 17.0" "a failing install does not stop the next"
grep -E '^16\.0 +failed' "$out" > /dev/null || fail "16.0 is not recorded as failed: $out"
grep -E '^17\.0 +ok' "$out" > /dev/null || fail "17.0 is not recorded as ok: $out"
has_call "xcrun simctl runtime delete IMG-16.0" || fail "the runtime of a failed version was not removed: $(cat "$STATE/calls")"
prep f2 "18.5"
echo 18.5 > "$dir/state-f2/device_version"
run f2 '16.0,17.0'
want_status 1 "a device on another runtime"
grep -F "does not begin with 16.0" "$err" > /dev/null || fail "the wrong runtime is not named: $err"
want_installed "16.0 17.0" "a device on another runtime does not stop the next"
has_call "xcrun simctl delete UDID-16.0" || fail "the device of a failed version was not deleted: $(cat "$STATE/calls")"
prep f3
echo 99.9 > "$dir/state-f3/safari_version"
run f3 '15.5,16.0'
want_status 1 "a wrong Safari"
grep -F "Safari '99.9' does not begin with 15.5" "$err" > /dev/null || fail "the wrong Safari is not named: $err"
grep -E '^15\.5 +failed' "$out" > /dev/null || fail "15.5 is not recorded as failed: $out"
ok "a failing install, a device on another runtime and a wrong Safari fail their version only, with the device and runtime still removed; the exit is 1"

# --- Xcode selection --------------------------------------------------------

# A runtime whose minimum SDK no Xcode on the image reaches fails before any
# install, naming the runtime and the Xcodes found, and its removal does not
# touch a runtime it never fetched.
prep oldx
rm -rf "${dir:?}/state-oldx/xcodes"
mkdir -p "$dir/state-oldx/xcodes/Xcode_16.0.app/Contents/Developer"
printf 'Xcode_16.0.app\t16.0\t18.0\n' > "$dir/state-oldx/xcodes.tsv"
run oldx '18.6,16.0'
want_status 1 "a runtime no Xcode covers"
grep -F "18.6" "$err" > /dev/null || fail "the runtime is not named: $(cat "$err")"
grep -F "Xcode_16.0.app" "$err" > /dev/null || fail "the Xcodes found are not named: $(cat "$err")"
grep -F "iphonesimulator18.0" "$err" > /dev/null || fail "the SDKs found are not named: $(cat "$err")"
want_installed "16.0" "a runtime no Xcode covers"
grep -E '^18\.6 +failed' "$out" > /dev/null || fail "18.6 is not recorded as failed: $out"
grep -E '^16\.0 +ok' "$out" > /dev/null || fail "16.0 did not run after the refusal: $out"
has_call "xcrun simctl runtime delete IMG-18.6" && fail "a runtime whose Xcode was missing was deleted: $(cat "$STATE/calls")"
ok "a runtime no Xcode covers fails before any install, naming the runtime and the Xcodes found, and the walk goes on"

# --- the time limit of one version ------------------------------------------

prep slow
run slow '16.0,17.0' HANG_BOOT=16.0 IOS_SIMULATOR_VERSION_LIMIT=3
want_status 1 "a version that hangs"
want_installed "16.0 17.0" "a version that hangs does not stop the next"
grep -E '^16\.0 +timed out after 3s' "$out" > /dev/null || fail "the timeout is not recorded: $out"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then fail "the hung command $pid still runs"; fi
has_call "xcrun simctl delete UDID-16.0" || fail "the device of the hung version was not deleted: $(cat "$STATE/calls")"
ok "a version that hangs is ended at the walk's limit for one version and the next version runs"

# --- the time limit of one version's removal -------------------------------

prep rmhang "16.0"
run rmhang '16.0' HANG_DELETE=1 IOS_SIMULATOR_REMOVAL_LIMIT=0.5
want_status 1 "a removal that never ends"
grep -F "did not end in 0.5 seconds" "$err" > /dev/null || { cat "$err"; fail "the removal that was ended is not named"; }
grep -E '^16\.0 +ok, not removed' "$out" > /dev/null || { cat "$out"; fail "the removal that was ended is not recorded as not removed"; }
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then fail "the removal that was ended still runs"; fi
ok "a removal that never ends is ended at IOS_SIMULATOR_REMOVAL_LIMIT, recorded as not removed, and the exit is 1"

# --- the summary ------------------------------------------------------------

prep sum "17.0"
rm -f "$dir/summary.md"
run sum '16.0,17.0,18.6' GITHUB_STEP_SUMMARY="$dir/summary.md" FAIL_INSTALL=16.0
grep -E "^iOS +result +seconds +free_gb$" "$out" > /dev/null || fail "no table header: $out"
grep -E '^17\.0 +ok ' "$out" > /dev/null || fail "17.0 has no row: $out"
grep -E '^18\.6 +ok ' "$out" > /dev/null || fail "18.6 has no row: $out"
grep -F '### iOS runtimes booted on one Mac' "$dir/summary.md" > /dev/null || fail "no heading in the step summary: $(cat "$dir/summary.md")"
grep -E '^[|] 16\.0 [|] failed [|] [0-9]+ [|] [0-9]+ [|]$' "$dir/summary.md" > /dev/null || fail "16.0 has no markdown row: $(cat "$dir/summary.md")"
grep -E '^[|] 18\.6 [|] ok [|] [0-9]+ [|] [0-9]+ [|]$' "$dir/summary.md" > /dev/null || fail "18.6 has no markdown row: $(cat "$dir/summary.md")"
grep -F '| --- |' "$dir/summary.md" > /dev/null || fail "no markdown rule line: $(cat "$dir/summary.md")"
prep sum2
rm -f "$dir/summary.md"
run sum2 '15.5'
[ ! -e "$dir/summary.md" ] || fail "a step summary was written with GITHUB_STEP_SUMMARY unset"
ok "the table goes to standard output and as markdown to the step summary, and nowhere else"

# --- a device that fails to boot fails its version by name -------------------

# The first boot is waited for with bootstatus -b, data migration included. A
# device whose boot fails fails its version by name, its device is removed, and
# the next version runs.
prep boot
echo 17.0 > "$dir/state-boot/boot_fails"
run boot '17.0,18.6'
want_status 1 "a device that fails to boot"
has_call "xcrun simctl bootstatus UDID-17.0 -b" || fail "the device was not waited for with bootstatus: $(cat "$STATE/calls")"
grep -F "ios-simulator: 17.0: the device did not boot" "$err" > /dev/null || fail "the version is not named: $err"
grep -E '^17\.0 +failed' "$out" > /dev/null || fail "17.0 is not recorded as failed: $out"
has_call "xcrun simctl delete UDID-17.0" || fail "the device of the version that did not boot was not deleted: $(cat "$STATE/calls")"
want_installed "17.0 18.6" "a device that fails to boot does not stop the next version"
ok "a device that fails to boot fails its version, naming it, and the walk goes on"

# A healthy first boot takes minutes, so progress without a terminal status is
# not a hang and is not ended at the command limit: a boot that prints
# non-terminal progress for longer than IOS_SIMULATOR_COMMAND_LIMIT and then
# Finished succeeds.
prep slowboot
echo 17.0 > "$dir/state-slowboot/boot_slow"
run slowboot '17.0' IOS_SIMULATOR_COMMAND_LIMIT=0.3
want_status 0 "a boot longer than the command limit that reaches Finished"
grep -E '^17\.0 +ok' "$out" > /dev/null || fail "17.0 is not recorded as ok: $out"
ok "a boot that prints progress for longer than the command limit and then Finished succeeds"

# A bootstatus that reaches a terminal status other than Finished is a boot that
# failed by itself: at once, without waiting for bootstatus to end or for the command
# limit, the device goes and a new one of its kind is booted. The version passes on it,
# and is proven on it, and the log says that a second device was needed and why.
said="ios-simulator: 17.0: the device did not boot: [2026-12-17 10:13:34 +0000] Status=3, isTerminal=YES, Elapsed=06:00. Data Migration Failed"
prep again
echo 17.0 > "$dir/state-again/boot_terminal_fail"
echo "Data Migration Failed" > "$dir/state-again/boot_terminal_text"
touch "$dir/state-again/second_boots"
run again '17.0' IOS_SIMULATOR_COMMAND_LIMIT=10
want_status 0 "a boot that failed by itself, and then one that did not"
grep -Fx "::warning::$said; booting once more, with a new device" "$out" > /dev/null || fail "the second device is not said, with its reason: $(cat "$out")"
if grep -F "::error::" "$out" "$err" > /dev/null; then fail "a version that passed has an error line: $(cat "$err")"; fi
has_call "xcrun simctl create ci 17.0 type-17.0 com.apple.CoreSimulator.SimRuntime.iOS-17-0" || fail "the new device is not of the first one's name, type and runtime: $(cat "$STATE/calls")"
[ "$(nth "xcrun simctl delete UDID-17.0")" -lt "$(nth "xcrun simctl create ci 17.0 type-17.0 com.apple.CoreSimulator.SimRuntime.iOS-17-0")" ] || fail "the device that did not boot was not deleted first: $(cat "$STATE/calls")"
[ "$(nth "xcrun simctl create ci 17.0 type-17.0 com.apple.CoreSimulator.SimRuntime.iOS-17-0")" -lt "$(nth "xcrun simctl bootstatus UDID-second -b")" ] || fail "the new device was not booted: $(cat "$STATE/calls")"
has_call "xcrun simctl get_app_container UDID-second com.apple.mobilesafari" || fail "the version is not proven on the new device: $(cat "$STATE/calls")"
has_call "xcrun simctl delete UDID-second" || fail "the new device is left behind: $(cat "$STATE/calls")"
[ "$(grep -c '^install ' "$STATE/calls")" = 1 ] || fail "the runtime was installed again: $(cat "$STATE/calls")"
if grep '^quiet ' "$STATE/calls" > /dev/null; then fail "a device older than iOS 27 lost its daemons"; fi
prep again27 "27.2"
add_xcode_27 again27
echo 27.2 > "$dir/state-again27/boot_terminal_fail"
echo "Data Migration Failed" > "$dir/state-again27/boot_terminal_text"
touch "$dir/state-again27/second_boots"
run again27 '27.2' IOS_SIMULATOR_COMMAND_LIMIT=10
want_status 0 "an iOS 27 device in place of one that did not boot"
[ "$(nth "quiet UDID-second")" -lt "$(nth "xcrun simctl bootstatus UDID-second -b")" ] || fail "the new iOS 27 device kept its daemons: $(cat "$STATE/calls")"
has_call "wait UDID-second 27.2" || fail "the new iOS 27 device was not waited for: $(cat "$STATE/calls")"
ok "a boot that failed by itself gets one new device of the same kind, on which the version is proven, and a warning says why"

# A second failure is the version's.
prep term
echo 17.0 > "$dir/state-term/boot_terminal_fail"
echo "Data Migration Failed" > "$dir/state-term/boot_terminal_text"
run term '17.0,18.6' IOS_SIMULATOR_COMMAND_LIMIT=10
want_status 1 "a terminal bootstatus that is not Finished"
grep -Fx "::error::$said; it was the second device" "$err" > /dev/null || fail "the second failure is not named: $(cat "$err")"
[ "$(grep -c "xcrun simctl create" "$STATE/calls")" = 1 ] || fail "not one new device, but $(grep -c "xcrun simctl create" "$STATE/calls"): $(cat "$STATE/calls")"
has_call "xcrun simctl delete UDID-second" || fail "the second device was not deleted: $(cat "$STATE/calls")"
grep -E '^17\.0 +failed' "$out" > /dev/null || fail "17.0 is not recorded as failed: $out"
grep -E '^18\.6 +ok' "$out" > /dev/null || fail "18.6 did not run after the terminal status: $out"
has_call "xcrun simctl delete UDID-17.0" || fail "the device of the terminal status was not deleted: $(cat "$STATE/calls")"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then fail "the bootstatus of the terminal status still runs"; fi
child="$(cat "$STATE/hung_child.pid")"
if kill -0 "$child" 2>/dev/null; then fail "a child of the terminal-status bootstatus still runs"; fi
ok "a second terminal bootstatus other than Finished fails its version, naming the status text, and no third device is made"

# A migration saved as failed with every plugin done, on a booted device that shows a page,
# is a device that booted: no second one is made, and a warning says what was taken for what.
# Anything less is the failed boot above.
# migrated <state-name> <phase of the second plugin>: the migrator's record of UDID-17.0.
migrated() {
  local prefs="$dir/state-$1/home/Library/Developer/CoreSimulator/Devices/UDID-17.0/data/Library/Preferences"
  mkdir -p "$prefs"
  python3 - "$prefs/com.apple.migration.plist" "$2" <<'PYTHON'
import plistlib, sys
key = "kDMMigrationPluginResultsPhaseDescription"
done = "kDMMigrationPhaseDescriptionDidFinishWithSuccess"
with open(sys.argv[1], "wb") as file:
    plistlib.dump({"DMLastMigrationResults": {"success": False},
                   "DMMigrationPluginResults": {"first": {key: done}, "second": {key: sys.argv[2]}}}, file)
PYTHON
}
# saved_failed <state-name> <phase>: a state whose first device ends with Data Migration Failed.
saved_failed() {
  prep "$1"
  echo 17.0 > "$dir/state-$1/boot_terminal_fail"
  echo "Data Migration Failed" > "$dir/state-$1/boot_terminal_text"
  touch "$dir/state-$1/second_boots"
  migrated "$1" "$2"
}
success=kDMMigrationPhaseDescriptionDidFinishWithSuccess
taken="::warning::ios-simulator: 17.0: bootstatus ended with Data Migration Failed, though every plugin"

saved_failed done_page "$success"
run done_page '17.0' IOS_SIMULATOR_COMMAND_LIMIT=10
want_status 0 "a migration saved as failed with every plugin done, and a page"
grep -F "$taken" "$out" > /dev/null || fail "what was taken for a boot is not said: $(cat "$out")"
has_call "page UDID-17.0" || fail "no page decided: $(cat "$STATE/calls")"
if grep "xcrun simctl create" "$STATE/calls" > /dev/null; then fail "a device that serves was replaced: $(cat "$STATE/calls")"; fi
grep -F "xcrun simctl spawn UDID-17.0 log show --info" "$STATE/calls" > /dev/null || fail "the migrator's info lines were not asked for: $(cat "$STATE/calls")"
[ -e "$STATE/results/ios-simulator-failed-boot-UDID-17.0-datamigrator.log" ] || fail "the migrator's lines were not kept"
ok "a booted device with every plugin done and a page is taken, with a warning, and its record is kept"

saved_failed done_nopage "$success"
run done_nopage '17.0' IOS_SIMULATOR_COMMAND_LIMIT=10 FAIL_PAGE=1
want_status 1 "the same with no page"
grep -F "::warning::ios-simulator: 17.0: no page on it, so the device did not boot" "$out" > /dev/null || fail "the missing page is not said: $(cat "$out")"
has_call "xcrun simctl create ci 17.0 type-17.0 com.apple.CoreSimulator.SimRuntime.iOS-17-0" || fail "no second device after no page: $(cat "$STATE/calls")"
ok "with no page the plist counts for nothing: a second device is made"

saved_failed plugin_failed kDMMigrationPhaseDescriptionDidFinishWithFailure
run plugin_failed '17.0' IOS_SIMULATOR_COMMAND_LIMIT=10
want_status 0 "a plugin that failed: the second device"
has_call "xcrun simctl create ci 17.0 type-17.0 com.apple.CoreSimulator.SimRuntime.iOS-17-0" || fail "a device with a failed plugin was taken: $(cat "$STATE/calls")"
if has_call "page UDID-17.0"; then fail "a device with a failed plugin was asked for a page"; fi
saved_failed not_booted "$success"
run not_booted '17.0' IOS_SIMULATOR_COMMAND_LIMIT=10 DEVICE_STATE=Shutdown
want_status 0 "a device that is not booted: the second device"
has_call "xcrun simctl create ci 17.0 type-17.0 com.apple.CoreSimulator.SimRuntime.iOS-17-0" || fail "a device that is not booted was taken: $(cat "$STATE/calls")"
prep stood_done
touch "$dir/state-stood_done/second_boots"
migrated stood_done "$success"
run stood_done '17.0' STILL_BOOT=17.0 IOS_SIMULATOR_STILL_LIMIT=1
want_status 0 "a boot that stood still: the second device"
if has_call "page UDID-17.0"; then fail "a boot that hung was taken for a saved failure"; fi
ok "a failed plugin, a device that is not booted and a boot that hung are failed boots as before"

# --- a device on its lock screen --------------------------------------------

locked=(IOS_SIMULATOR_UNLOCK_LIMIT=0.3 IOS_SIMULATOR_UNLOCK_PAUSE=0.1)
prep unlocked
run unlocked '17.0' "${locked[@]}"
want_status 0 "a device that boots unlocked"
grep -Fx "ios-simulator: 17.0: the screen is unlocked" "$out" > /dev/null || fail "the unlocked screen is not said: $(cat "$out")"
[ "$(grep -c "xcrun simctl bootstatus UDID-17.0 -b" "$STATE/calls")" = 1 ] || fail "an unlocked device was booted again: $(cat "$STATE/calls")"
prep locked_once
run locked_once '17.0' LOCKED_BOOTS=1 "${locked[@]}"
want_status 0 "a device locked after its first boot only"
grep -F "::warning::ios-simulator: 17.0: the device is still on its lock screen 0.3 seconds after its boot" "$out" > /dev/null || fail "the lock is not said: $(cat "$out")"
[ "$(grep -c "xcrun simctl bootstatus UDID-17.0 -b" "$STATE/calls")" = 2 ] || fail "not booted exactly twice: $(cat "$STATE/calls")"
[ "$(nth "xcrun simctl shutdown UDID-17.0")" -lt "$(grep -n -x "xcrun simctl bootstatus UDID-17.0 -b" "$STATE/calls" | sed -n 2p | cut -d: -f1)" ] ||
  fail "the locked device was not shut down before its second boot: $(cat "$STATE/calls")"
has_call "page UDID-17.0" || fail "no page on the unlocked device: $(cat "$STATE/calls")"
if grep -F "simctl create ci 17.0" "$STATE/calls" > /dev/null; then fail "a locked device was replaced by a new one"; fi
prep locked_twice
run locked_twice '17.0,18.6' LOCKED_BOOTS=2 "${locked[@]}"
want_status 1 "a device locked after both boots"
grep -F "::error::ios-simulator: 17.0: the device is still locked after its second boot" "$err" > /dev/null || fail "the lock is not named: $(cat "$err")"
if has_call "page UDID-17.0"; then fail "a locked device was asked for a page: $(cat "$STATE/calls")"; fi
has_call "xcrun simctl delete UDID-17.0" || fail "the locked device was not deleted: $(cat "$STATE/calls")"
want_installed "17.0 18.6" "a locked device does not stop the next version"
prep unanswered
run unanswered '17.0' NO_LOCKSTATE=1 "${locked[@]}"
want_status 0 "a device that does not say whether it is locked"
grep -F "::warning::ios-simulator: 17.0: the device did not say whether its screen is locked, so that was not checked" "$out" > /dev/null || fail "the check that did not run is not said: $(cat "$out")"
if grep -F "the screen is unlocked" "$out" > /dev/null; then fail "an unanswered check is said to have passed"; fi
ok "a locked device is booted once more, fails by name when it stays locked, and one that does not answer is said not to be checked"

# A boot that says nothing new for IOS_SIMULATOR_STILL_LIMIT hangs: it gets a new device
# too, long before the boot limit. One that goes on saying something may take longer.
stood="ios-simulator: 17.0: the device did not boot: it stood at 'Waiting on BackBoard' for 1 seconds"
prep still
touch "$dir/state-still/second_boots"
run still '17.0' STILL_BOOT=17.0 IOS_SIMULATOR_STILL_LIMIT=1 PATH="$dir/noisy:$dir/bin:$PATH"
want_status 0 "a boot that stood still, and then one that did not"
grep -Fx "::warning::$stood; booting once more, with a new device" "$out" > /dev/null || fail "the hang is not said, with its line: $(cat "$out")"
grep -F "the booted devices of the stub" "$out" > /dev/null || fail "the load of the Mac is not printed at a hang: $(cat "$out")"
has_call "xcrun simctl get_app_container UDID-second com.apple.mobilesafari" || fail "the version is not proven on the new device: $(cat "$STATE/calls")"
if kill -0 "$(cat "$STATE/hung.pid")" 2>/dev/null; then fail "the bootstatus that stood still still runs"; fi
prep still2
run still2 '17.0,18.6' STILL_BOOT=17.0 IOS_SIMULATOR_STILL_LIMIT=1
want_status 1 "two boots that stood still"
grep -Fx "::error::$stood; it was the second device" "$err" > /dev/null || fail "the second hang is not named: $(cat "$err")"
[ "$(grep -c "xcrun simctl create" "$STATE/calls")" = 1 ] || fail "a third device was made: $(cat "$STATE/calls")"
grep -E '^18\.6 +ok' "$out" > /dev/null || fail "18.6 did not run after the hangs: $out"
prep moving
run moving '17.0' MOVING_BOOT=17.0 IOS_SIMULATOR_STILL_LIMIT=2
want_status 0 "a boot longer than the limit of a hang that goes on saying something"
if grep "xcrun simctl create" "$STATE/calls" > /dev/null; then fail "a boot that moved got a second device: $(cat "$STATE/calls")"; fi
ok "a boot that says nothing new for IOS_SIMULATOR_STILL_LIMIT gets one new device, and one that moves is waited for"

# A device that never reports a terminal status is ended at the boot limit, and
# the walk goes on.
prep neverboots
run neverboots '16.0,17.0' HANG_BOOT=16.0 IOS_SIMULATOR_BOOT_LIMIT=0.5
want_status 1 "a device that never boots"
grep -F "::error::ios-simulator: 16.0: the device did not boot: 'xcrun simctl bootstatus UDID-16.0 -b' did not end in 0.5 seconds" "$err" > /dev/null || fail "the boot limit is not named: $err"
grep -F "the booted devices of the stub" "$out" > /dev/null || fail "the booted devices are not printed: $out"
grep -E '^16\.0 +failed' "$out" > /dev/null || fail "16.0 is not recorded as failed: $out"
grep -E '^17\.0 +ok' "$out" > /dev/null || fail "17.0 did not run after the boot that never ended: $out"
if kill -0 "$(cat "$STATE/hung.pid")" 2>/dev/null; then fail "the bootstatus that never ended still runs"; fi
if grep "xcrun simctl create" "$STATE/calls" > /dev/null; then fail "a hang got a second device, and took the limit twice: $(cat "$STATE/calls")"; fi
ok "a device that never boots is ended at IOS_SIMULATOR_BOOT_LIMIT with no second device, and the next version runs"

# A bootstatus that prints Finished and then hangs is ended at the command
# limit, naming the command, and its version fails.
prep finhang
echo 17.0 > "$dir/state-finhang/boot_finished_hang"
run finhang '17.0,18.6' IOS_SIMULATOR_COMMAND_LIMIT=1
want_status 1 "a bootstatus that hangs after Finished"
grep -F "xcrun simctl bootstatus UDID-17.0 -b" "$err" > /dev/null || fail "the hung command is not named: $err"
grep -F "did not end in 1 seconds" "$err" > /dev/null || fail "the command limit is not named: $err"
grep -E '^17\.0 +failed' "$out" > /dev/null || fail "17.0 is not recorded as failed: $out"
grep -E '^18\.6 +ok' "$out" > /dev/null || fail "18.6 did not run after the hung bootstatus: $out"
has_call "xcrun simctl delete UDID-17.0" || fail "the device of the hung bootstatus was not deleted: $(cat "$STATE/calls")"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then fail "the bootstatus that hung after Finished still runs"; fi
child="$(cat "$STATE/hung_child.pid")"
if kill -0 "$child" 2>/dev/null; then fail "a child of the bootstatus that hung after Finished still runs"; fi
ok "a bootstatus that hangs after Finished is ended at the command limit, naming the command"

[ "$(leftovers)" = 0 ] || fail "the work folder was left behind: $(find "$dir/tmp")"
ok "the work folder is gone after every run"

echo "boot_runtimes_test: all cases pass"
