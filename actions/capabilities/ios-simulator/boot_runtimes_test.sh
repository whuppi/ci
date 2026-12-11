#!/usr/bin/env bash
# Proves boot_runtimes.sh offline. Nothing is downloaded, installed or booted:
# stubs stand in for xcrun, install_runtime.sh, the plist reader and the command
# that runs as root, and every call is logged. Covers:
#   selection  the lines taken for each image and class set; no line for the
#              image and classes prints that and exits 0; an image that is not
#              macos-15 or macos-26 is refused
#   parts      INPUTS_PART takes the lines of that part only, with and without
#              classes and with IOS_SIMULATOR_ONLY; empty takes every part
#   order      the commands of one version, in order, with the line's model
#   removal    a runtime the machine listed before is never removed (a listed
#              17.0.1 answers 17.0); one that was fetched is: a download by its
#              disk image's id, a package by its folder, as root
#   failure    a version that fails to install, boots on the wrong runtime or
#              has the wrong Safari is recorded, still has its device and
#              fetched runtime removed, and the next version runs; the exit is 1
#   limit      a version that hangs is ended with what it started at its limit,
#              and the next version runs
#   summary    the table on standard output and the markdown in the step
#              summary file; nothing is written when it is unset
#   cleanup    the work folder is gone after every run
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/boot_runtimes.sh"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/tmp" "$dir/runtimes"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -------------------------------------------------------------
# State lives in $STATE (a folder per case): `calls` is the log, `runtimes.json`
# is what `simctl list runtimes -j` prints (the install adds the version it
# fetches), `images.json` what `simctl runtime list -j` prints.

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "xcrun $*" >> "$STATE/calls"
case "$1 $2 $3" in
  "simctl list runtimes") cat "$STATE/runtimes.json"; exit 0 ;;
  "simctl runtime list") cat "$STATE/images.json"; exit 0 ;;
  "simctl runtime delete") exit 0 ;;
esac
case "$1 $2" in
  "simctl list")
    v="$(cat "$STATE/current")"
    [ ! -e "$STATE/device_version" ] || v="$(cat "$STATE/device_version")"
    jq -n --arg r "com.apple.CoreSimulator.SimRuntime.iOS-${v//./-}" --arg u "UDID-$(cat "$STATE/current")" '{devices: {($r): [{udid: $u}]}}' ;;
  "simctl bootstatus")
    if [ "${HANG_BOOT:-}" = "$(cat "$STATE/current")" ]; then echo "$$" > "$STATE/hung.pid"; exec sleep 30; fi ;;
  "simctl shutdown" | "simctl delete") ;;
  "simctl get_app_container") echo "$STATE/safari" ;;
  *) echo "unexpected xcrun call: $*" >&2; exit 1 ;;
esac
STUB

cat > "$dir/bin/install" <<'STUB'
#!/usr/bin/env bash
echo "install $INPUTS_RUNTIME $INPUTS_MODEL" >> "$STATE/calls"
echo "$INPUTS_RUNTIME" > "$STATE/current"
case " ${FAIL_INSTALL:-} " in *" $INPUTS_RUNTIME "*) echo "install failed" >&2; exit 1 ;; esac
jq --arg v "$INPUTS_RUNTIME" 'if any(.runtimes[]; .version == $v) then . else .runtimes += [{identifier: ("com.apple.CoreSimulator.SimRuntime.iOS-" + ($v | gsub("\\."; "-"))), version: $v, platform: "iOS", isAvailable: true}] end' \
  "$STATE/runtimes.json" > "$STATE/runtimes.new"
mv "$STATE/runtimes.new" "$STATE/runtimes.json"
echo "udid=UDID-$INPUTS_RUNTIME" >> "$RESULT_FILE"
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
chmod +x "$dir/bin"/*

# A table of every kind of line: base, package, download, a point release beside
# its release, the second image and several parts. Fields are tab separated.
table="$dir/runtimes.txt"
{
  echo "# a test table"
  echo "# excluded version: 15.0"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 15.5 package macos-15 base 'iPhone 13' 1
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 16.0 download macos-15 pair-wise 'iPhone 14' 1
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 17.0 download macos-15 pair-wise 'iPhone 15' 2
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 17.0.1 download macos-15 pair-wise 'iPhone 15' 2
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 18.6 download macos-15 pair-wise 'iPhone SE (3rd generation)' 3
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 26.4 download macos-26 pair-wise 'iPhone 17' 1
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' 26.5 download macos-26 pair-wise 'iPhone 17' 2
} > "$table"

# prep <state-name> [<listed versions>]: a state folder; the machine lists the
# versions given. Every version of the table has a disk image with its own id.
prep() {
  local s="$dir/state-$1"
  mkdir -p "$s"
  : > "$s/calls"
  echo none > "$s/current"
  printf '%s\n' ${2:-} | jq -R -s '{runtimes: [split("\n")[] | select(length > 0) | {
    identifier: ("com.apple.CoreSimulator.SimRuntime.iOS-" + gsub("\\."; "-")),
    version: ., platform: "iOS", isAvailable: true}]}' > "$s/runtimes.json"
  jq -n '[("16.0", "17.0", "17.0.1", "18.6", "26.4", "26.5")] | map({key: ("IMG-" + .), value: {version: .}}) | from_entries' > "$s/images.json"
}

# run <state-name> <image> <classes> [VAR=value ...]: runs the script with the
# stubs; sets $status and $STATE.
run() {
  STATE="$dir/state-$1"
  local image="$2" classes="$3"
  shift 3
  status=0
  env STATE="$STATE" PATH="$dir/bin:$PATH" \
    IOS_SIMULATOR_TABLE="$table" IOS_SIMULATOR_INSTALL="$dir/bin/install" \
    IOS_SIMULATOR_AS_ROOT="$dir/bin/asroot" IOS_SIMULATOR_RUNTIMES_DIR="$dir/runtimes" \
    IOS_SIMULATOR_PLISTBUDDY="$dir/bin/plist" IOS_SIMULATOR_TMP="$dir/tmp" \
    INPUTS_IMAGE="$image" INPUTS_CLASSES="$classes" "$@" \
    bash "$script" > "$STATE/out" 2> "$STATE/err" || status=$?
}

installed() { grep -E '^install ' "$STATE/calls" | cut -d' ' -f2 | tr '\n' ' ' | sed 's/ $//' || true; }
nth() { grep -n -x -F -- "$1" "$STATE/calls" | sed -n 1p | cut -d: -f1 || true; }
has_call() { grep -F -x -- "$1" "$STATE/calls" > /dev/null; }
leftovers() { find "$dir/tmp" -mindepth 1 | wc -l | tr -d ' '; }
want_installed() {
  local got
  got="$(installed)"
  [ "$got" = "$1" ] || { cat "$STATE/err" >&2; fail "$2: installed '$got', want '$1'"; }
}
want_status() { [ "$status" = "$1" ] || { cat "$STATE/err" >&2; fail "$2: exit $status, want $1: $(cat "$STATE/out")"; }; }

# --- selection --------------------------------------------------------------

prep sel1 "15.5 16.0 17.0 17.0.1 18.6 26.4 26.5"
run sel1 macos-15 base
want_status 0 "base on macos-15"
want_installed "15.5" "base on macos-15"
prep sel2 "15.5 16.0 17.0 17.0.1 18.6 26.4 26.5"
run sel2 macos-15 "base pair-wise"
want_status 0 "base and pair-wise on macos-15"
want_installed "15.5 16.0 17.0 17.0.1 18.6" "base and pair-wise on macos-15"
prep sel3 "26.4 26.5"
run sel3 macos-26 pair-wise
want_status 0 "pair-wise on macos-26"
want_installed "26.4 26.5" "pair-wise on macos-26"
prep sel4
run sel4 macos-26 base
want_status 0 "no line for macos-26 and base"
want_installed "" "no line for macos-26 and base"
grep -F "nothing to boot" "$STATE/out" > /dev/null || fail "no line for the image and classes is not said: $(cat "$STATE/out")"
prep sel5
run sel5 macos-15 ""
want_status 0 "no classes"
want_installed "" "no classes"
prep sel6
run sel6 macos-14 base
want_status 1 "an image that is not accepted"
want_installed "" "an image that is not accepted"
grep -F "expected macos-15 or macos-26" "$STATE/err" > /dev/null || fail "the refusal does not say what is accepted: $(cat "$STATE/err")"
ok "the lines taken for each image and classes; nothing to boot exits 0; a bad image is refused"

# --- the parts --------------------------------------------------------------

prep pt1 "15.5 16.0 17.0 17.0.1 18.6"
run pt1 macos-15 "base pair-wise" INPUTS_PART=1
want_status 0 "part 1"
want_installed "15.5 16.0" "part 1 with both classes"
prep pt2
run pt2 macos-15 "pair-wise" INPUTS_PART=1
want_status 0 "part 1, pair-wise"
want_installed "16.0" "part 1 with the class pair-wise"
prep pt3
run pt3 macos-15 "base pair-wise" INPUTS_PART=2
want_installed "17.0 17.0.1" "part 2"
prep pt4
run pt4 macos-15 "base" INPUTS_PART=2
want_status 0 "part 2, base"
want_installed "" "part 2 holds no base line"
grep -F "nothing to boot" "$STATE/out" > /dev/null || fail "a part with no line for the classes is not said: $(cat "$STATE/out")"
prep pt5
run pt5 macos-15 "base pair-wise" INPUTS_PART=3 IOS_SIMULATOR_ONLY="17.0 18.6"
want_installed "18.6" "part 3 with IOS_SIMULATOR_ONLY"
prep pt6
run pt6 macos-15 "base pair-wise" INPUTS_PART=1 IOS_SIMULATOR_ONLY="18.6"
want_status 0 "part 1 with a version of part 3"
want_installed "" "part 1 with a version of part 3"
prep pt7
run pt7 macos-26 "pair-wise" INPUTS_PART=2
want_installed "26.5" "part 2 on macos-26"
prep pt8
run pt8 macos-15 "base pair-wise" INPUTS_PART=9
want_status 0 "a part no line has"
want_installed "" "a part no line has"
prep pt9
run pt9 macos-15 "base pair-wise" INPUTS_PART=
want_installed "15.5 16.0 17.0 17.0.1 18.6" "an empty part"
ok "INPUTS_PART takes the lines of one part, with and without classes and IOS_SIMULATOR_ONLY; empty takes every part"

# --- the order of one version, with the line's model -----------------------

prep ord2
run ord2 macos-15 base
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
has_call "plist -c Print :CFBundleShortVersionString $dir/state-ord2/safari/Info.plist" || fail "Safari's version was not read: $(cat "$STATE/calls")"
grep -F "Filesystem" "$STATE/out" > /dev/null || fail "the free disk is not printed: $(cat "$STATE/out")"
grep -F '::group::iOS 15.5' "$STATE/out" > /dev/null && grep -F '::endgroup::' "$STATE/out" > /dev/null || fail "the version has no log group: $(cat "$STATE/out")"
prep ord3 "16.0"
run ord3 macos-15 "pair-wise"
has_call "install 16.0 iPhone 14" || fail "the model of the line is not passed: $(cat "$STATE/calls")"
has_call "install 18.6 iPhone SE (3rd generation)" || fail "a model with spaces and brackets is not passed whole: $(cat "$STATE/calls")"
ok "one version's commands run in order with the line's model, inside a group, with the disk printed"

# --- removal ----------------------------------------------------------------

mkdir -p "$dir/runtimes/iOS 15.5.simruntime"
prep rm1 "15.5 16.0 17.0.1 18.6"
run rm1 macos-15 "base pair-wise"
want_status 0 "listed and fetched runtimes"
[ -d "$dir/runtimes/iOS 15.5.simruntime" ] || fail "a package runtime that was listed before was removed"
has_call "xcrun simctl runtime delete IMG-16.0" && fail "a listed download runtime was removed: $(cat "$STATE/calls")"
has_call "xcrun simctl runtime delete IMG-17.0" && fail "17.0, answered by a listed 17.0.1, was removed: $(cat "$STATE/calls")"
has_call "xcrun simctl runtime delete IMG-17.0.1" && fail "a listed 17.0.1 was removed: $(cat "$STATE/calls")"
has_call "xcrun simctl runtime list -j" && fail "the disk images were listed with nothing to remove: $(cat "$STATE/calls")"
prep rm2
run rm2 macos-15 "base pair-wise"
want_status 0 "fetched runtimes"
[ ! -e "$dir/runtimes/iOS 15.5.simruntime" ] || fail "a fetched package runtime was not removed"
for v in 16.0 17.0 17.0.1 18.6; do
  has_call "xcrun simctl runtime delete IMG-$v" || fail "a fetched download runtime $v was not removed by its image id: $(cat "$STATE/calls")"
done
has_call "root rm -rf $dir/runtimes/iOS 15.5.simruntime" || fail "the package runtime was not removed as root: $(cat "$STATE/calls")"
ok "a listed runtime (17.0 by a listed 17.0.1 too) is never removed; a fetched one is, a download by its image id and a package by its folder as root"

# --- failures ---------------------------------------------------------------

prep f1
run f1 macos-15 "pair-wise" FAIL_INSTALL=16.0
want_status 1 "a failing install"
want_installed "16.0 17.0 17.0.1 18.6" "a failing install does not stop the next"
grep -E '^16\.0 +download +failed ' "$STATE/out" > /dev/null || fail "16.0 is not recorded as failed: $(cat "$STATE/out")"
grep -E '^17\.0 +download +ok ' "$STATE/out" > /dev/null || fail "17.0 is not recorded as ok: $(cat "$STATE/out")"
prep f2 "18.5"
echo 18.5 > "$dir/state-f2/device_version"
run f2 macos-15 "pair-wise"
want_status 1 "a device on another runtime"
grep -F "does not begin with 16.0" "$STATE/out" > /dev/null || fail "the wrong runtime is not named: $(cat "$STATE/out")"
want_installed "16.0 17.0 17.0.1 18.6" "a device on another runtime does not stop the next"
has_call "xcrun simctl delete UDID-16.0" || fail "the device of a failed version was not deleted: $(cat "$STATE/calls")"
has_call "xcrun simctl runtime delete IMG-16.0" || fail "the runtime of a failed version was not removed: $(cat "$STATE/calls")"
prep f3
echo 99.9 > "$dir/state-f3/safari_version"
run f3 macos-15 "base"
want_status 1 "a wrong Safari"
grep -F "Safari '99.9' does not begin with 15.5" "$STATE/out" > /dev/null || fail "the wrong Safari is not named: $(cat "$STATE/out")"
grep -E '^15\.5 +package +failed ' "$STATE/out" > /dev/null || fail "15.5 is not recorded as failed: $(cat "$STATE/out")"
ok "a failing install, a device on another runtime and a wrong Safari fail their version only, with the device and runtime still removed; the exit is 1"

# --- the limit --------------------------------------------------------------

prep lim
SECONDS=0
run lim macos-15 "pair-wise" HANG_BOOT=16.0 IOS_SIMULATOR_VERSION_LIMIT=2
want_status 1 "a version that hangs"
[ "$SECONDS" -lt 25 ] || fail "the hanging version was not ended at its limit ($SECONDS seconds)"
want_installed "16.0 17.0 17.0.1 18.6" "a version that hangs does not stop the next"
grep -E '^16\.0 +download +timed out after 2s' "$STATE/out" > /dev/null || fail "the timeout is not recorded: $(cat "$STATE/out")"
pid="$(cat "$STATE/hung.pid")"
if kill -0 "$pid" 2>/dev/null; then fail "the hung command $pid still runs"; fi
has_call "xcrun simctl delete UDID-16.0" || fail "the device of the hung version was not deleted: $(cat "$STATE/calls")"
ok "a version that hangs is ended with what it started at its limit and the next version runs"

# --- the summary ------------------------------------------------------------

prep sum "17.0"
rm -f "$dir/summary.md"
run sum macos-15 "pair-wise" GITHUB_STEP_SUMMARY="$dir/summary.md" FAIL_INSTALL=16.0
grep -E '^version +from +result +seconds$' "$STATE/out" > /dev/null || fail "no table header: $(cat "$STATE/out")"
grep -E '^17\.0 +listed +ok +[0-9]+$' "$STATE/out" > /dev/null || fail "17.0 (listed) has no row: $(cat "$STATE/out")"
grep -E '^18\.6 +download +ok +[0-9]+$' "$STATE/out" > /dev/null || fail "18.6 has no row: $(cat "$STATE/out")"
grep -F '### iOS runtimes booted on macos-15' "$dir/summary.md" > /dev/null || fail "no heading in the step summary: $(cat "$dir/summary.md")"
grep -E '^[|] 16\.0 [|] download [|] failed [|] [0-9]+ [|]$' "$dir/summary.md" > /dev/null || fail "16.0 has no markdown row: $(cat "$dir/summary.md")"
grep -E '^[|] 17\.0 [|] listed [|] ok [|] [0-9]+ [|]$' "$dir/summary.md" > /dev/null || fail "17.0 has no markdown row: $(cat "$dir/summary.md")"
grep -F '| --- |' "$dir/summary.md" > /dev/null || fail "no markdown rule line: $(cat "$dir/summary.md")"
prep sum2
rm -f "$dir/summary.md"
run sum2 macos-15 "base"
[ ! -e "$dir/summary.md" ] || fail "a step summary was written with GITHUB_STEP_SUMMARY unset"
ok "the table goes to standard output and as markdown to the step summary, and nowhere else"

[ "$(leftovers)" = 0 ] || fail "the work folder was left behind: $(find "$dir/tmp")"
ok "the work folder is gone after every run"

echo "boot_runtimes_test: all cases pass"
