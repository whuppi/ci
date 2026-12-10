#!/usr/bin/env bash
# Proves boot_levels.sh offline. Stubs take the place of adb_start.sh,
# emulator_version.sh and emulator.sh (the run stub starts a process that keeps
# running until it is killed, as the emulator does), a fake SDK holds an adb stub
# and the system images, and HOME and the temporary folder are the test's own.
# Every level has a limit of two seconds. Covers:
#   levels    which lines of the table each set of classes takes, in the table's
#             order, and an error for classes that take none
#   steps     the scripts of one level and their order, the environment they get,
#             and the command that reads the device's level (37.0 gives 37)
#   clean up  the AVD, the system image and the emulator are gone before the
#             next level starts
#   failures  a level that fails, that reports another level or that hangs is
#             recorded, the next level still runs and the exit is 1
#   report    the table on standard output and the markdown in the step summary
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

sdk="$dir/sdk"
mkdir -p "$sdk/platform-tools" "$dir/stubs"
cat > "$dir/levels.txt" <<'TABLE'
# a test table
21	default	base
22	default	pair-wise

30	aosp_atd	base
37.0	aosp_atd	pair-wise
TABLE

# adb: the level the device reports is the one the AVD was made for, or WRONG_SDK.
cat > "$sdk/platform-tools/adb" <<'STUB'
#!/usr/bin/env bash
echo "adb $*" >> "$LOG"
case "$*" in
  *"getprop ro.build.version.sdk"*) printf '%s\r\n' "${WRONG_SDK:-${INPUTS_API_LEVEL%%.*}}" ;;
esac
exit 0
STUB
cat > "$dir/stubs/adb_start.sh" <<'STUB'
#!/usr/bin/env bash
echo "adb_start $INPUTS_API_LEVEL" >> "$LOG"
STUB
# Installs the level's image through the real tag table.
cat > "$dir/stubs/version.sh" <<'STUB'
#!/usr/bin/env bash
echo "version $INPUTS_API_LEVEL" >> "$LOG"
tag="$(bash "$HERE/image_tag.sh" "$INPUTS_API_LEVEL")"
mkdir -p "$ANDROID_HOME/system-images/android-$INPUTS_API_LEVEL/$tag/x86_64"
echo "images: $(find "$ANDROID_HOME/system-images" -name x86_64 | wc -l | tr -d ' ')" >> "$LOG"
[ "${FAIL_STEP:-}" != "version $INPUTS_API_LEVEL" ] || exit 1
STUB
# Creates the AVD when there is none and starts a process that runs until killed;
# HANG_LEVEL never returns, FAIL_LEVEL returns 1.
cat > "$dir/stubs/run.sh" <<'STUB'
#!/usr/bin/env bash
[ "$1" = run ] || { echo "run stub: first argument is not run: $1" >&2; exit 2; }
shift
echo "run $INPUTS_API_LEVEL $1 [snap=$SNAP_FLAG reconcile=$INPUTS_RECONCILE]" >> "$LOG"
avd="$HOME/.android/avd"
if [ -d "$avd/test.avd" ] || [ -f "$avd/test.ini" ]; then echo "stale AVD at $INPUTS_API_LEVEL" >> "$LOG"; fi
mkdir -p "$avd/test.avd"
touch "$avd/test.ini"
sleep 30 > /dev/null 2>&1 &
echo $! > "$ANDROID_EMULATOR_TMP/emulator.pid"
echo $! >> "$ANDROID_EMULATOR_TMP/emulator.pids"
[ "${HANG_LEVEL:-}" != "$INPUTS_API_LEVEL" ] || exec sleep 30
[ "${FAIL_LEVEL:-}" != "$INPUTS_API_LEVEL" ] || exit 1
bash -c "$1"
STUB
chmod +x "$sdk/platform-tools/adb"

fresh() {
  rm -rf "${dir:?}/home" "${dir:?}/tmp" "${sdk:?}/system-images"
  mkdir -p "$dir/home" "$dir/tmp"
  : > "$dir/log"
  : > "$dir/summary"
}
# run <expected exit> <classes> [VAR=value...]: output in $dir/out, calls in $dir/log.
run() {
  local want="$1" classes="$2" got=0
  shift 2
  env ANDROID_HOME="$sdk" HOME="$dir/home" ANDROID_EMULATOR_TMP="$dir/tmp" LOG="$dir/log" HERE="$here" \
    INPUTS_CLASSES="$classes" ANDROID_EMULATOR_LEVELS="$dir/levels.txt" ANDROID_EMULATOR_LEVEL_SECONDS=2 \
    ANDROID_EMULATOR_ADB_START_SCRIPT="$dir/stubs/adb_start.sh" ANDROID_EMULATOR_VERSION_SCRIPT="$dir/stubs/version.sh" \
    ANDROID_EMULATOR_RUN_SCRIPT="$dir/stubs/run.sh" GITHUB_STEP_SUMMARY="$dir/summary" "$@" \
    bash "$here/boot_levels.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want for classes: $classes"; }
}
# Every process the run stub started as the emulator has ended.
emulators_down() {
  local p
  [ -s "$dir/tmp/emulator.pids" ] || fail "the run stub started no emulator"
  while read -r p; do
    if kill -0 "$p" 2>/dev/null; then kill -9 "$p" 2>/dev/null || true; fail "emulator process $p is still running"; fi
  done < "$dir/tmp/emulator.pids"
}
# The levels the run stub saw, in order.
booted() { sed -n 's/^run \([0-9.]*\) .*/\1/p' "$dir/log" | tr '\n' ' ' | sed 's/ $//'; }

# --- levels ----------------------------------------------------------------

fresh
run 0 base
[ "$(booted)" = "21 30" ] || fail "base took: $(booted)"
fresh
run 0 pair-wise
[ "$(booted)" = "22 37.0" ] || fail "pair-wise took: $(booted)"
fresh
run 0 "base pair-wise"
[ "$(booted)" = "21 22 30 37.0" ] || fail "base pair-wise took: $(booted)"
ok "each set of classes takes its lines of the table, in the table's order"

fresh
run 1 nothing
[ -z "$(booted)" ] || fail "classes that match nothing booted: $(booted)"
has "$dir/out" "::error::android-emulator: no level of $dir/levels.txt has a class among: nothing"
got=0
env -u INPUTS_CLASSES ANDROID_HOME="$sdk" bash "$here/boot_levels.sh" > "$dir/out" 2>&1 || got=$?
[ "$got" != 0 ] || fail "no classes: the script passed"
has "$dir/out" "INPUTS_CLASSES is not set"
ok "classes that take no level, and no classes, are errors"

# --- steps -----------------------------------------------------------------

fresh
run 0 "base pair-wise"
# adb_start, version and run, in that order, for each level in turn.
calls="$(grep -E '^(adb_start|version|run) ' "$dir/log" | sed 's/^\([a-z_]*\) \([0-9.]*\).*/\1:\2/' | tr '\n' ' ')"
want="adb_start:21 version:21 run:21 adb_start:22 version:22 run:22 adb_start:30 version:30 run:30 adb_start:37.0 version:37.0 run:37.0 "
[ "$calls" = "$want" ] || fail "the order of the scripts: $calls"
has "$dir/log" "run 21 level=\"\$(\"\$ANDROID_HOME/platform-tools/adb\" shell getprop ro.build.version.sdk | tr -d \"\\r\")"
has "$dir/log" "test \"\$level\" = 37 [snap=-no-snapshot reconcile=false]"
hasnt "$dir/log" "test \"\$level\" = 37.0"
grep -c '^adb shell getprop ro.build.version.sdk' "$dir/log" | grep -Fx 4 >/dev/null || { cat "$dir/log" >&2; fail "the device was not asked for its level once per level"; }
grep -c '::group::API level' "$dir/out" | grep -Fx 4 >/dev/null || fail "not one group per level"
grep -c '::endgroup::' "$dir/out" | grep -Fx 4 >/dev/null || fail "not one endgroup per level"
ok "adb_start, the version script and emulator.sh run, in order, cold and without reconcile; 37.0 is checked as 37; one group per level"

# --- clean up --------------------------------------------------------------

hasnt "$dir/log" "stale AVD"
hasnt "$dir/log" "images: 2"
[ ! -d "$dir/home/.android/avd/test.avd" ] || fail "the AVD is left after the last level"
[ -z "$(find "$sdk/system-images" -mindepth 1 2>/dev/null)" ] || fail "a system image is left after the last level"
pid="$(cat "$dir/tmp/emulator.pid" 2>/dev/null || true)"
[ -z "$pid" ] || fail "the emulator's pid file is left"
has "$dir/out" "Filesystem"
emulators_down
ok "the AVD and the system image are gone before the next level, and after the last; the emulator is stopped; the disk is printed"

# --- failures --------------------------------------------------------------

fresh
run 1 "base pair-wise" FAIL_LEVEL=22
[ "$(booted)" = "21 22 30 37.0" ] || fail "a failing level stopped the next: $(booted)"
has "$dir/out" "::error::android-emulator: API level 22: fail after"
hasnt "$dir/log" "stale AVD"
hasnt "$dir/log" "images: 2"
awk '$1 == 22 && $3 == "fail" { f = 1 } $1 == 21 && $3 == "pass" { a = 1 } $1 == 37.0 && $3 == "pass" { b = 1 } END { exit !(f && a && b) }' "$dir/out" || { cat "$dir/out" >&2; fail "the table does not show 21 pass, 22 fail, 37.0 pass"; }
ok "a failing level is recorded, the next still runs, the exit is 1, nothing of it is left"

fresh
run 1 "base pair-wise" FAIL_STEP="version 30"
[ "$(booted)" = "21 22 37.0" ] || fail "an install that failed was followed by a run: $(booted)"
awk '$1 == 30 && $3 == "fail" { f = 1 } END { exit !f }' "$dir/out" || fail "a failed install is not a failed level"
hasnt "$dir/log" "images: 2"
ok "a level whose image does not install does not boot and the next still runs"

fresh
run 1 base WRONG_SDK=20
awk '$1 == 21 && $3 == "fail" { a = 1 } $1 == 30 && $3 == "fail" { b = 1 } END { exit !(a && b) }' "$dir/out" || { cat "$dir/out" >&2; fail "a device that reports another level did not fail"; }
ok "a device that reports another level fails the level"

fresh
start=$SECONDS
run 1 base HANG_LEVEL=21
took=$((SECONDS - start))
[ "$took" -lt 12 ] || fail "a hanging level was not ended at its limit: ${took}s"
[ "$(booted)" = "21 30" ] || fail "a hanging level stopped the next: $(booted)"
awk '$1 == 21 && $3 == "timeout" { f = 1 } $1 == 30 && $3 == "pass" { p = 1 } END { exit !(f && p) }' "$dir/out" || { cat "$dir/out" >&2; fail "the table does not show 21 timeout, 30 pass"; }
has "$dir/out" "::error::android-emulator: API level 21: timeout after"
hasnt "$dir/log" "stale AVD"
emulators_down
ok "a level that hangs is ended at its limit, recorded as timeout, and the next still runs"

# --- report ----------------------------------------------------------------

fresh
run 0 base
grep -E '^level +tag +result +seconds$' "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "no table header on standard output"; }
grep -E '^21 +default +pass +[0-9]+$' "$dir/out" >/dev/null || fail "no row for 21 on standard output"
grep -E '^30 +aosp_atd +pass +[0-9]+$' "$dir/out" >/dev/null || fail "no row for 30 on standard output"
has "$dir/summary" "| level | tag | result | seconds |"
has "$dir/summary" "| --- | --- | --- | --- |"
grep -E '^[|] 21 [|] default [|] pass [|] [0-9]+ [|]$' "$dir/summary" >/dev/null || { cat "$dir/summary" >&2; fail "no markdown row for 21"; }
grep -E '^[|] 30 [|] aosp_atd [|] pass [|] [0-9]+ [|]$' "$dir/summary" >/dev/null || fail "no markdown row for 30"
ok "the table is printed, and appended to the step summary as markdown"

echo "boot_levels_test: all cases pass"
