#!/usr/bin/env bash
# Tests: boot_runtimes.sh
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
#   reclaim   the delete that says "did not reclaim its MobileAsset: <path>"
#             is followed by the removal of that path's `<hash>.asset` folder,
#             as root and only after the machine is asked; a delete that
#             reclaimed is not, a path outside the asset root is refused by
#             name, and a machine whose System Integrity Protection is on is
#             refused
#   failure   a version that fails to install, boots on the wrong runtime or has
#             the wrong Safari still has its device and fetched runtime removed,
#             and the next version runs; the exit is 1
#   limit     a version that hangs is ended at the walk's limit and the next
#             version runs
#   boot      a device is booted with simctl boot and polled until it lists as
#             Booted: one Booted after a few polls passes, with Safari read from
#             the runtime's runtimeRoot; one that never lists as Booted fails
#             its version by name, and the walk goes on
#   summary   the table of results on standard output and as markdown in the
#             step summary file named by GITHUB_STEP_SUMMARY; nothing is written
#             when it is unset
#   cleanup   the work folder is gone after every run
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/boot_runtimes.sh"

dir=$(mktemp -d)
trap 'rm -rf "${dir:?}"' EXIT
mkdir -p "$dir/bin" "$dir/tmp" "$dir/runtimes" "$dir/assets"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -------------------------------------------------------------
# State lives in $STATE (a folder per case): `calls` is the log, `runtimes.json`
# is what `simctl list runtimes -j` prints (the install adds the version it
# fetches), `images.json` what `simctl runtime list -j` prints, and
# `delete_out` — when it exists — is what `simctl runtime delete` answers.

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "xcrun $*" >> "$STATE/calls"
case "$1 $2 $3" in
  "simctl list runtimes") cat "$STATE/runtimes.json"; exit 0 ;;
  "simctl runtime list") cat "$STATE/images.json"; exit 0 ;;
  "simctl runtime delete")
    [ ! -e "$STATE/delete_out" ] || cat "$STATE/delete_out"
    exit 0 ;;
esac
case "$1 $2" in
  "simctl list")
    v="$(cat "$STATE/current")"
    [ ! -e "$STATE/device_version" ] || v="$(cat "$STATE/device_version")"
    # A boot makes the device Booted at the boot_after-th listing after it; a
    # never_boots folder keeps it Shutdown for good.
    state=Shutdown
    if [ -e "$STATE/boot_requested" ]; then
      n=$(( $(cat "$STATE/polls") + 1 ))
      echo "$n" > "$STATE/polls"
      if [ "$n" -ge "$(cat "$STATE/boot_after")" ] && [ ! -e "$STATE/never_boots" ]; then state=Booted; fi
    fi
    jq -n --arg r "com.apple.CoreSimulator.SimRuntime.iOS-${v//./-}" --arg u "UDID-$(cat "$STATE/current")" --arg s "$state" '{devices: {($r): [{udid: $u, state: $s}]}}' ;;
  "simctl boot")
    echo 0 > "$STATE/polls"
    : > "$STATE/boot_requested"
    if [ "${HANG_BOOT:-}" = "$(cat "$STATE/current")" ]; then echo "$$" > "$STATE/hung.pid"; exec sleep 30; fi ;;
  "simctl shutdown" | "simctl delete") rm -f "$STATE/boot_requested" ;;
  *) echo "unexpected xcrun call: $*" >&2; exit 1 ;;
esac
STUB

cat > "$dir/bin/install" <<'STUB'
#!/usr/bin/env bash
echo "install $INPUTS_RUNTIME $INPUTS_MODEL" >> "$STATE/calls"
echo "$INPUTS_RUNTIME" > "$STATE/current"
case " ${FAIL_INSTALL:-} " in *" $INPUTS_RUNTIME "*) echo "install failed" >&2; exit 1 ;; esac
jq --arg v "$INPUTS_RUNTIME" --arg root "$STATE/root/$INPUTS_RUNTIME" 'if any(.runtimes[]; .version == $v) then . else .runtimes += [{identifier: ("com.apple.CoreSimulator.SimRuntime.iOS-" + ($v | gsub("\\."; "-"))), version: $v, platform: "iOS", isAvailable: true, runtimeRoot: $root}] end' \
  "$STATE/runtimes.json" > "$STATE/runtimes.new"
mv "$STATE/runtimes.new" "$STATE/runtimes.json"
mkdir -p "$STATE/root/$INPUTS_RUNTIME/Applications/MobileSafari.app"
: > "$STATE/root/$INPUTS_RUNTIME/Applications/MobileSafari.app/Info.plist"
echo "udid=UDID-$INPUTS_RUNTIME" >> "$RESULT_FILE"
STUB

cat > "$dir/bin/plist" <<'STUB'
#!/usr/bin/env bash
echo "plist $*" >> "$STATE/calls"
for last; do :; done
[ -f "$last" ] || { echo "plist: no file $last" >&2; exit 1; }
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
chmod +x "$dir/bin"/*

# A table in the shape runtimes.txt has: the machine-read columns line, then
# version, how, runner, class, model and major, tab separated.
table="$dir/runtimes.txt"
{
  echo "# a test table"
  echo "# columns: version how runner class model major"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 15.5 package macos-15 pair-wise 'iPhone 13' 15
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 16.0 download macos-15 pair-wise 'iPhone 14' 16
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 17.0 download macos-15 pair-wise 'iPhone 15' 17
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 17.0.1 download macos-15 pair-wise 'iPhone 15' 17
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 18.6 download macos-15 pair-wise 'iPhone SE (3rd generation)' 18
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 26.4 download macos-26 pair-wise 'iPhone 17' 26
} > "$table"

# prep <state-name> [<listed versions>]: a state folder; the machine lists the
# versions given. Every version of the table has a disk image with its own id.
prep() {
  local s="$dir/state-$1"
  mkdir -p "$s"
  : > "$s/calls"
  echo none > "$s/current"
  echo 1 > "$s/boot_after"
  for v in ${2:-}; do
    mkdir -p "$s/root/$v/Applications/MobileSafari.app"
    : > "$s/root/$v/Applications/MobileSafari.app/Info.plist"
  done
  printf '%s\n' ${2:-} | jq -R -s --arg s "$s" '{runtimes: [split("\n")[] | select(length > 0) | {
    identifier: ("com.apple.CoreSimulator.SimRuntime.iOS-" + gsub("\\."; "-")),
    version: ., platform: "iOS", isAvailable: true, runtimeRoot: ($s + "/root/" + .)}]}' > "$s/runtimes.json"
  jq -n '[("16.0", "17.0", "17.0.1", "18.6", "26.4")] | map({key: ("IMG-" + .), value: {version: .}}) | from_entries' > "$s/images.json"
}

# run <state-name> <list> [VAR=value ...]: runs the script with the stubs;
# sets $status, $STATE, $out, $err.
run() {
  STATE="$dir/state-$1"
  local list="$2"
  shift 2
  status=0
  env STATE="$STATE" PATH="$dir/bin:$PATH" \
    IOS_SIMULATOR_TABLE="$table" IOS_SIMULATOR_INSTALL="$dir/bin/install" \
    IOS_SIMULATOR_AS_ROOT="$dir/bin/asroot" IOS_SIMULATOR_RUNTIMES_DIR="$dir/runtimes" \
    IOS_SIMULATOR_ASSET_ROOT="$dir/assets" \
    IOS_SIMULATOR_PLISTBUDDY="$dir/bin/plist" IOS_SIMULATOR_TMP="$dir/tmp" \
    IOS_SIMULATOR_VERSION_LIMIT=2 RUNTIMES="$list" "$@" \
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
  "xcrun simctl boot UDID-15.5"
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
has_call "plist -c Print :CFBundleShortVersionString $dir/state-ord/root/15.5/Applications/MobileSafari.app/Info.plist" || fail "Safari's version was not read from runtimeRoot: $(cat "$STATE/calls")"
grep -F "Filesystem" "$out" > /dev/null || fail "the free disk is not printed: $out"
grep -F '::group::iOS 15.5' "$out" > /dev/null && grep -F '::endgroup::' "$out" > /dev/null || fail "the version has no log group: $out"
grep -E '^15\.5 +ok +[0-9]+ +[0-9]+$' "$out" > /dev/null || fail "the table row lacks the free disk: $out"
prep ord2 "16.0"
run ord2 '16.0,18.6'
has_call "install 16.0 iPhone 14" || fail "the model of the line is not passed: $(cat "$STATE/calls")"
has_call "install 18.6 iPhone SE (3rd generation)" || fail "a model with spaces and brackets is not passed whole: $(cat "$STATE/calls")"
want_status 0 "two fetched downloads"
ok "one version's commands run in order with the model of its line, inside a group, with the disk printed"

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

# reclaimed: the delete answered without the MobileAsset line, so nothing else
# is asked of the machine and no asset folder is touched.
prep rec1
mkdir -p "$dir/assets/AAA1.asset/AssetData"
printf 'Removed the runtime\n' > "$dir/state-rec1/delete_out"
run rec1 '18.6'
want_status 0 "a delete that reclaimed"
has_call "xcrun simctl runtime delete IMG-18.6" || fail "the runtime was not deleted: $(cat "$STATE/calls")"
if grep -F "csrutil" "$STATE/calls" > /dev/null; then fail "the machine was asked about protection without being told to reclaim"; fi
[ -d "$dir/assets/AAA1.asset" ] || fail "an asset folder was removed although the delete reclaimed"
ok "a delete that reclaimed its MobileAsset removes no asset folder"

# not reclaimed: the answer names the path; the folder beside it goes, as root,
# after the machine is asked and answers that protection is off.
prep rec2
mkdir -p "$dir/assets/BBB2.asset/AssetData"
printf 'Removed the runtime, but did not reclaim its MobileAsset: %s/BBB2.asset/AssetData/\n' "$dir/assets" > "$dir/state-rec2/delete_out"
run rec2 '18.6'
want_status 0 "a delete that did not reclaim"
has_call "csrutil status" || fail "the machine was not asked about protection: $(cat "$STATE/calls")"
has_call "root rm -rf $dir/assets/BBB2.asset" || fail "the asset folder was not removed as root: $(cat "$STATE/calls")"
[ ! -e "$dir/assets/BBB2.asset" ] || fail "the asset folder is still there"
ok "the delete that leaves its asset is followed by the removal of the named folder, as root and only after the machine says protection is off"

# a path outside the asset root is refused with the path named, and the walk
# records the version as not removed.
prep rec3
mkdir -p "$dir/elsewhere/CCC3.asset/AssetData"
printf 'Removed the runtime, but did not reclaim its MobileAsset: %s/CCC3.asset/AssetData/\n' "$dir/elsewhere" > "$dir/state-rec3/delete_out"
run rec3 '18.6'
want_status 1 "an asset path outside the root"
grep -F "not one folder named <hash>.asset under $dir/assets" "$err" > /dev/null || fail "the outside path was not refused by name: $err"
if grep -F "CCC3" "$STATE/calls" | grep -F "rm -rf" > /dev/null; then fail "a folder outside the root was removed: $(cat "$STATE/calls")"; fi
[ -d "$dir/elsewhere/CCC3.asset" ] || fail "the refused folder is gone"
grep -E '^18\.6 +ok, not removed' "$out" > /dev/null || fail "the refusal is not in the table: $out"
ok "an asset path outside the runtime-asset folder is refused by name and recorded"

# protection on: the folder stays, the refusal says what was asked.
prep rec4
mkdir -p "$dir/assets/DDD4.asset/AssetData"
printf 'Removed the runtime, but did not reclaim its MobileAsset: %s/DDD4.asset/AssetData/\n' "$dir/assets" > "$dir/state-rec4/delete_out"
printf 'System Integrity Protection status: enabled.\n' > "$dir/state-rec4/sip"
run rec4 '18.6'
want_status 1 "a machine with protection on"
grep -F "can only be removed with System Integrity Protection off" "$err" > /dev/null || fail "the enabled machine was not refused: $err"
[ -d "$dir/assets/DDD4.asset" ] || fail "the folder was removed with protection on"
ok "a machine whose System Integrity Protection is on is refused with a clear line"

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

# --- the time limit of one version ------------------------------------------

prep slow
SECONDS=0
run slow '16.0,17.0' HANG_BOOT=16.0
want_status 1 "a version that hangs"
[ "$SECONDS" -lt 25 ] || fail "the hanging version was not ended at its limit ($SECONDS seconds)"
want_installed "16.0 17.0" "a version that hangs does not stop the next"
grep -E '^16\.0 +timed out after 2s' "$out" > /dev/null || fail "the timeout is not recorded: $out"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then fail "the hung command $pid still runs"; fi
has_call "xcrun simctl delete UDID-16.0" || fail "the device of the hung version was not deleted: $(cat "$STATE/calls")"
ok "a version that hangs is ended at the walk's limit for one version and the next version runs"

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

# --- the boot: Booted is proven by polling, not by the first-boot migration --

# A device that lists as Booted at the third listing after the boot: the version
# passes, the device is booted with simctl boot and never with bootstatus, and
# Safari is read from the runtime's own files under runtimeRoot.
prep poll
echo 3 > "$dir/state-poll/boot_after"
run poll '17.0' IOS_SIMULATOR_VERSION_LIMIT=30
want_status 0 "a device that is Booted after a few polls"
[ "$(grep -c -x -F 'xcrun simctl list devices -j' "$STATE/calls")" -ge 3 ] || fail "the device was not polled until it was Booted: $(cat "$STATE/calls")"
has_call "xcrun simctl boot UDID-17.0" || fail "the device was not booted with simctl boot: $(cat "$STATE/calls")"
if grep -F "bootstatus" "$STATE/calls" > /dev/null; then fail "bootstatus was called: $(cat "$STATE/calls")"; fi
has_call "plist -c Print :CFBundleShortVersionString $dir/state-poll/root/17.0/Applications/MobileSafari.app/Info.plist" || fail "Safari was not read from runtimeRoot: $(cat "$STATE/calls")"
ok "a device that reaches Booted after a few polls passes: simctl boot, no bootstatus, Safari read from runtimeRoot"

# A device that never lists as Booted: the version fails naming it, its device
# and its fetched runtime are removed, the next version runs, and the exit is 1.
prep never
touch "$dir/state-never/never_boots"
run never '17.0,18.6' IOS_SIMULATOR_VERSION_LIMIT=30 IOS_SIMULATOR_LIMIT=3
want_status 1 "a device that never reaches Booted"
grep -F "ios-simulator: 17.0: the device did not reach Booted in 3 seconds" "$err" > /dev/null || fail "the version is not named: $err"
grep -E '^17\.0 +failed' "$out" > /dev/null || fail "17.0 is not recorded as failed: $out"
has_call "xcrun simctl delete UDID-17.0" || fail "the device of the version that never booted was not deleted: $(cat "$STATE/calls")"
want_installed "17.0 18.6" "a device that never boots does not stop the next version"
ok "a device that never reaches Booted fails its version, naming it, and the walk goes on"

[ "$(leftovers)" = 0 ] || fail "the work folder was left behind: $(find "$dir/tmp")"
ok "the work folder is gone after every run"

echo "boot_runtimes_test: all cases pass"
