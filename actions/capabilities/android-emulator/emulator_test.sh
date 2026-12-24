#!/usr/bin/env bash
# Tests: emulator.sh android_emulator_limits.sh settle.sh prepare.sh
# Proves emulator.sh offline. Stubs of adb, the emulator and avdmanager stand in
# a fake SDK, HOME and the temporary folder are the test's own, and a stub takes
# the place of the teardown watchdog. Covers:
#   snapshot  the AVD is created, the emulator boots cold with no snapshot flag,
#             the kill saves default_boot; an emulator that never settles saves
#             nothing and leaves no partial snapshot
#   run       the AVD is created only when missing; the launch flags; the order
#             of unlock, animations, command and kill; the command's status is
#             the script's; one more cold boot when a resumed snapshot does not
#             settle, and the errors when that fails too; a key that hangs once is
#             asked again, one never taken is named; an emulator that dies while
#             the command runs
#   usage     missing arguments and missing environment
# Run by `make test-tools`.
set -euo pipefail
# The Command-line Tools version tool/versions.env pins: its avdmanager is the one used.
clt="$(sed -n 's/^ANDROID_CMDLINE_TOOLS_VERSION="\(.*\)"$/\1/p' "$(cd "$(dirname "$0")/../../.." && pwd)/tool/versions.env")"

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

sdk="$dir/sdk"
mkdir -p "$sdk/platform-tools" "$sdk/emulator" "$sdk/cmdline-tools/$clt/bin" "$dir/bin"

# adb -s emulator-5554 <command...>, or adb kill-server | start-server.
# BOOT_MODE: ok (boots), never, cold-only (boots only from a cold launch).
cat > "$sdk/platform-tools/adb" <<'STUB'
#!/usr/bin/env bash
echo "adb $*" >> "$LOG"
case "$*" in
  *"emu kill"*) touch "$STATE/kill" ;;
  *"getprop sys.boot_completed"*)
    [ -z "${ADB_HANGS:-}" ] || exec sleep 30
    case "${BOOT_MODE:-ok}" in
      ok) printf '1\r\n' ;;
      cold-only) if tail -n 1 "$STATE/flags" | grep -F -- ' -no-snapshot ' >/dev/null; then printf '1\r\n'; fi ;;
    esac ;;
  *"service check settings"*) echo "Service settings: not found" ;;
  *"service check"*) looks="$(cat "$STATE/service-looks" 2>/dev/null | wc -l | tr -d ' ')"; if [ "$looks" -lt "${SERVICE_SLOW:-0}" ]; then echo x >> "$STATE/service-looks"; else echo "Service $6: found"; fi ;;
  *"settings get global airplane_mode_on"*) [ -n "${NO_SETTINGS:-}" ] || printf '0\r\n' ;;
  *"getprop init.svc.bootanim"*) case "${BOOTANIM:-stopped}" in none) ;; *) printf '%s\r\n' "${BOOTANIM:-stopped}" ;; esac ;;
  *"pm path android"*) echo "package:/system/framework/framework-res.apk" ;;
  *"input keyevent"*)
    [ -z "${PREPARE_FAIL:-}" ] || exit 1
    # INPUT_HANGS: "once" hangs the first key of the run, "always" every one.
    case "${INPUT_HANGS:-}" in
      once) [ -f "$STATE/hung" ] || { touch "$STATE/hung"; exec sleep 30; } ;;
      always) exec sleep 30 ;;
    esac ;;
esac
exit 0
STUB
# The emulator runs until adb is asked to kill it. EMU_SAVE: leave default_boot
# behind when killed; EMU_PARTIAL: leave a partial snapshot as soon as it starts;
# EMU_DIES: exit at once.
cat > "$sdk/emulator/emulator" <<'STUB'
#!/usr/bin/env bash
echo "emulator $*" >> "$LOG"
echo "$*" >> "$STATE/flags"
echo "emulator boot log line"
rm -f "$STATE/kill"
[ -z "${EMU_DIES:-}" ] || exit 3
[ -z "${EMU_PARTIAL:-}" ] || mkdir -p "$HOME/.android/avd/test.avd/snapshots/partial"
until [ -f "$STATE/kill" ]; do sleep 0.1; done
[ -z "${EMU_STUCK:-}" ] || exec sleep 30
[ -z "${EMU_SAVE:-}" ] || mkdir -p "$HOME/.android/avd/test.avd/snapshots/default_boot"
STUB
cat > "$sdk/cmdline-tools/$clt/bin/avdmanager" <<'STUB'
#!/usr/bin/env bash
echo "avdmanager $*" >> "$LOG"
cat > /dev/null
mkdir -p "$HOME/.android/avd/test.avd"
if [ -n "${AVD_TARGET_ZERO:-}" ]; then echo "target=android-0" > "$HOME/.android/avd/test.ini"; else echo "target=android-30" > "$HOME/.android/avd/test.ini"; fi
STUB
# The teardown watchdog: logs its command, can kill the emulator, exits CMD_EXIT.
cat > "$dir/watchdog.sh" <<'STUB'
#!/usr/bin/env bash
echo "watchdog $1 [report=${INPUTS_REPORT_JSON:-}]" >> "$LOG"
if [ -n "${WD_HANG:-}" ]; then sleep 30; fi
if [ -n "${WD_KILL_EMU:-}" ]; then kill -9 "$(cat "$ANDROID_EMULATOR_TMP/emulator.pid")"; sleep 0.1; fi
exit "${CMD_EXIT:-0}"
STUB
chmod +x "$sdk/platform-tools/adb" "$sdk/emulator/emulator" "$sdk/cmdline-tools/$clt/bin/avdmanager" "$dir/watchdog.sh"

# fresh: a new home, temporary folder and call log.
fresh() {
  rm -rf "${dir:?}/home" "${dir:?}/tmp" "${dir:?}/state"
  mkdir -p "$dir/home" "$dir/tmp" "$dir/state"
  : > "$dir/log"
}
# run <expected exit> <args...> -- [VAR=value...]: output in $dir/out, calls in $dir/log.
run() {
  local want="$1" got=0 args=()
  shift
  while [ "$1" != -- ]; do args+=("$1"); shift; done
  shift
  # The row's time, from setup's start clock taken now: the command runs under it.
  printf 'export SETUP_START_CLOCK=%s\n' "$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time')" > "$dir/setup-env.sh"
  env ANDROID_HOME="$sdk" INPUTS_API_LEVEL=30 HOME="$dir/home" ANDROID_EMULATOR_TMP="$dir/tmp" STATE="$dir/state" LOG="$dir/log" \
    ANDROID_EMULATOR_WATCHDOG="$dir/watchdog.sh" \
    ROW_MAKE=test-x ROW_TIMEOUT=5 ROW_RUN_RESERVE_LIMIT=0 INPUTS_ENV_FILE="$dir/setup-env.sh" \
    INPUTS_REPORT_JSON=test-results/x.json "$@" \
    bash "$here/emulator.sh" ${args[@]+"${args[@]}"} > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want for: ${args[*]-}"; }
}

# --- snapshot ------------------------------------------------------------

fresh
run 0 snapshot -- EMU_SAVE=1 BOOTANIM=none
has "$dir/out" "emulator.sh: settled after"
has "$dir/log" "avdmanager create avd --force -n test --abi x86_64 --package system-images;android-30;aosp_atd;x86_64"
has "$dir/log" "emulator -port 5554 -avd test -gpu swiftshader_indirect -no-window -noaudio -no-boot-anim"
has "$dir/log" "adb -s emulator-5554 emu kill"
has "$dir/out" "emulator.sh: boot_completed after"
has "$dir/out" "emulator.sh: snapshot default_boot saved"
[ -d "$dir/home/.android/avd/test.avd/snapshots/default_boot" ] || fail "snapshot: default_boot is missing"
grep -Fx 'hw.ramSize=2048M' "$dir/home/.android/avd/test.avd/config.ini" >/dev/null || fail "snapshot: the phone's memory is not set in its config.ini"
if grep -F 'disk.dataPartition.size=4096M' "$dir/home/.android/avd/test.avd/config.ini" >/dev/null; then fail "the rule's own image got the larger user data"; fi
ok "snapshot: the AVD is created, the emulator boots with no snapshot flag, settles and is killed, default_boot is saved"

# An emulator that exits without saving.
rm -rf "$dir/home/.android/avd/test.avd/snapshots"
: > "$dir/log"
run 1 snapshot -- EMU_SAVE=
has "$dir/out" "::error::android-emulator: the emulator exited without saving default_boot"
hasnt "$dir/log" "avdmanager"
ok "snapshot: an emulator that saves nothing is an error; an AVD that exists is not created again"

fresh
run 1 snapshot -- BOOT_MODE=never EMU_PARTIAL=1 ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "::error::android-emulator: the emulator never settled; no snapshot is saved"
has "$dir/out" "emulator boot log line"
[ ! -e "$dir/home/.android/avd/test.avd/snapshots" ] || fail "snapshot: a partial snapshot was left"
ok "snapshot: an emulator that never settles is an error, shows its log and leaves no snapshot"

# Android 7 has no service named settings: every case above settled with the
# stub saying so. A device whose settings command gives no answer does not.
fresh
run 1 snapshot -- NO_SETTINGS=1 EMU_PARTIAL=1 ANDROID_EMULATOR_SETTLE_LIMIT=0.3
grep -E "the settings command did not answer: 'settings_probe' did not succeed in [0-9.]+ seconds" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the settings step is not named with the time left"; }

# The services take their first 8 looks (about 1 s here) of one 6 s window; the
# settings step must then be waited for with only the time left, so its expiry
# line shows less than the whole window, not the full 6 s a window of its own
# would show.
fresh
run 1 snapshot -- SERVICE_SLOW=8 NO_SETTINGS=1 EMU_PARTIAL=1 ANDROID_EMULATOR_SETTLE_LIMIT=6 ANDROID_EMULATOR_SETTLE_PAUSE=0.1
left="$(sed -n "s/^::error::the settings command did not answer: 'settings_probe' did not succeed in \([0-9.]*\) seconds$/\1/p" "$dir/out")"
{ [ -n "$left" ] && awk -v l="$left" 'BEGIN { exit !(l > 1 && l < 5.5) }'; } || { cat "$dir/out" >&2; fail "the settings step did not get only the time left: '$left'"; }
ok "a services step that eats most of the window leaves the settings step only the rest"
ok "snapshot: a device with no settings service settles, and one whose settings command gives no answer does not"

# Level 37.0 has no boot animation service when started with -no-boot-anim:
# an empty property is "over" (the success case above, BOOTANIM=none); one that
# says running is not.
fresh
run 1 snapshot -- BOOTANIM=running EMU_PARTIAL=1 ANDROID_EMULATOR_SETTLE_LIMIT=0.3
grep -E "the package manager did not answer: 'package_probe' did not succeed in [0-9.]+ seconds" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the package manager step is not named with the time left"; }
ok "snapshot: a device with no boot animation service settles, and one whose animation still runs does not"

# An adb call that never returns is ended, so the boot limit is still a limit.
fresh
start=$SECONDS
run 1 snapshot -- ADB_HANGS=1 ANDROID_EMULATOR_ADB_LIMIT=0.3 ANDROID_EMULATOR_BOOT_LIMIT=0.3 EMU_PARTIAL=1
[ $((SECONDS - start)) -lt 20 ] || fail "snapshot: a hanging adb held the script for $((SECONDS - start))s"
has "$dir/out" "no boot_completed: 'boot_probe' did not succeed in 0.3 seconds"
ok "snapshot: an adb call that hangs is ended after its seconds, and the wait for the boot ends at its limit"

# --- run -----------------------------------------------------------------

fresh
run 3 run 'make test-x' -- SNAP_FLAG=-no-snapshot-save CMD_EXIT=3
grep -E '^(avdmanager|emulator|adb .*(input keyevent|settings put|emu kill)|watchdog)' "$dir/log" | sed 's/^adb -s emulator-5554 //' > "$dir/steps"
cat > "$dir/want" <<'WANT'
avdmanager create avd --force -n test --abi x86_64 --package system-images;android-30;aosp_atd;x86_64
emulator -port 5554 -avd test -no-snapshot-save -gpu swiftshader_indirect -no-window -noaudio -no-boot-anim
shell input keyevent 82
shell settings put global window_animation_scale 0.0
shell settings put global transition_animation_scale 0.0
shell settings put global animator_duration_scale 0.0
watchdog make test-x [report=test-results/x.json]
emu kill
WANT
cmp -s "$dir/steps" "$dir/want" || { diff "$dir/want" "$dir/steps" >&2 || true; fail "run: the order of the steps differs"; }
ok "run: create the AVD, launch with the flag, unlock, animations off, the command through the watchdog, kill; its status 3 is the script's"

# An AVD that exists is kept, and no flag means no snapshot flag.
mkdir -p "$dir/home/.android/avd/test.avd"; touch "$dir/home/.android/avd/test.ini"
: > "$dir/log"
run 0 run 'true' -- SNAP_FLAG=
hasnt "$dir/log" "avdmanager"
has "$dir/log" "emulator -port 5554 -avd test -gpu swiftshader_indirect -no-window -noaudio -no-boot-anim"
ok "run: an AVD that exists is not created again, and an empty SNAP_FLAG adds no flag"

# API 24 has no ATD image: the AVD is made from the default image. API 20 has none at all.
fresh
run 0 run 'true' -- INPUTS_API_LEVEL=24
has "$dir/log" "avdmanager create avd --force -n test --abi x86_64 --package system-images;android-24;default;x86_64"
fresh
run 1 run 'true' -- INPUTS_API_LEVEL=20
has "$dir/out" "::error::android-emulator: no x86_64 system image for API level 20"
hasnt "$dir/log" "emulator -port"
ok "run: the AVD of API 24 comes from the default image; a level with no image fails before any launch"

# An avdmanager that writes target=android-0 is refused before any launch.
fresh
run 1 run 'true' -- AVD_TARGET_ZERO=1
has "$dir/out" "::error::android-emulator: the AVD's target is android-0"
hasnt "$dir/log" "emulator -port"
ok "an AVD whose target is android-0 is refused before the emulator starts"

# A row that names an image tag: the AVD is made from it; a tag the level lacks
# fails before any launch.
fresh
run 0 run 'true' -- INPUTS_IMAGE=google_apis
has "$dir/log" "avdmanager create avd --force -n test --abi x86_64 --package system-images;android-30;google_apis;x86_64"
grep -Fx 'disk.dataPartition.size=4096M' "$dir/home/.android/avd/test.avd/config.ini" >/dev/null || fail "a named image's phone has no room for an APK"
fresh
run 1 run 'true' -- INPUTS_API_LEVEL=27 INPUTS_IMAGE=google_apis
has "$dir/out" "::error::android-emulator: no x86_64 system image tagged google_apis for API level 27"
hasnt "$dir/log" "emulator -port"
ok "run: INPUTS_IMAGE names the image the AVD is made from; a tag the level lacks fails before any launch"

# Firefox for Android is installed after the unlock and before the command,
# only when the row asks; a failed install stops the emulator and never runs the command.
cat > "$dir/install_firefox.sh" <<'STUB'
#!/usr/bin/env bash
echo "install_firefox" >> "$LOG"
exit "${INSTALL_EXIT:-0}"
STUB
fresh
run 0 run 'true' -- INPUTS_FIREFOX_ANDROID=true ANDROID_EMULATOR_INSTALL_FIREFOX="$dir/install_firefox.sh"
grep -E '^(adb .*(animator_duration_scale|emu kill)|install_firefox|watchdog)' "$dir/log" | sed 's/^adb -s emulator-5554 //' > "$dir/steps"
printf 'shell settings put global animator_duration_scale 0.0\ninstall_firefox\nwatchdog true [report=test-results/x.json]\nemu kill\n' > "$dir/want"
cmp -s "$dir/steps" "$dir/want" || { diff "$dir/want" "$dir/steps" >&2 || true; fail "run: Firefox is not installed between the unlock and the command"; }
fresh
run 0 run 'true' -- INPUTS_FIREFOX_ANDROID=false ANDROID_EMULATOR_INSTALL_FIREFOX="$dir/install_firefox.sh"
hasnt "$dir/log" "install_firefox"
fresh
run 1 run 'true' -- INPUTS_FIREFOX_ANDROID=true INSTALL_EXIT=1 ANDROID_EMULATOR_INSTALL_FIREFOX="$dir/install_firefox.sh"
has "$dir/log" "adb -s emulator-5554 emu kill"
hasnt "$dir/log" "watchdog"
ok "run: Firefox is installed only for a row that asks, before the command; a failed install stops the emulator and the command never runs"

# A resumed snapshot that does not settle: one more boot, cold.
fresh
run 0 run 'true' -- SNAP_FLAG=-no-snapshot-save BOOT_MODE=cold-only ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "::warning::the emulator did not settle; booting once more, cold"
[ "$(grep -c '^emulator ' "$dir/log")" = 2 ] || fail "run: two launches expected"
tail -n 1 "$dir/state/flags" | grep -F -- '-no-snapshot -gpu' >/dev/null || fail "run: the second launch is not cold"
has "$dir/log" "watchdog true"
ok "run: a resumed snapshot that does not settle is stopped and booted once more, cold, then the command runs"

fresh
run 1 run 'true' -- SNAP_FLAG=-no-snapshot BOOT_MODE=never ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "::error::android-emulator: the emulator did not settle on a cold boot either"
hasnt "$dir/log" "watchdog"
ok "run: a cold boot that does not settle is an error, and the command never runs"

fresh
run 1 run 'true' -- EMU_DIES=1 BOOT_MODE=never
has "$dir/out" "emulator.sh: the emulator exited"
has "$dir/out" "::error::android-emulator: the emulator did not settle on a cold boot either"
ok "run: an emulator that exits at once is reported as exited"

# A device can have published the input service and not take a key yet: the
# first one hangs, the next is taken, and the command runs.
fresh
run 0 run 'true' -- INPUT_HANGS=once ANDROID_EMULATOR_ADB_LIMIT=0.3
[ "$(grep -c 'input keyevent 82' "$dir/log")" = 2 ] || fail "run: the key was not asked for twice"
[ "$(grep -c '^emulator ' "$dir/log")" = 1 ] || fail "run: a slow first key cost a second boot"
has "$dir/log" "watchdog true"
ok "run: a first key that hangs is ended and asked again, and the command runs on the same boot"

# One that never takes a key fails at the settle limit, naming the call, with the
# crash log; on a cold boot too, and the command never runs.
fresh
start=$SECONDS
run 1 run 'true' -- INPUT_HANGS=always ANDROID_EMULATOR_ADB_LIMIT=0.3 ANDROID_EMULATOR_SETTLE_LIMIT=1
[ $((SECONDS - start)) -lt 25 ] || fail "run: a key that is never taken held the script for $((SECONDS - start))s"
has "$dir/out" "the device did not take input and settings: 'prepare_probe' did not succeed in"
has "$dir/out" "::error::android-emulator: the last call not taken: adb shell input keyevent 82 (a call is ended after 0.3s)"
has "$dir/out" "::group::the phone's crash log"
has "$dir/log" "logcat -b crash -d"
has "$dir/out" "::error::android-emulator: the emulator did not settle on a cold boot either"
hasnt "$dir/log" "watchdog"
has "$dir/log" "adb -s emulator-5554 emu kill"
ok "run: a key that is never taken is an error that names the call, and the command never runs"

# A call that fails is named too.
fresh
run 1 snapshot -- PREPARE_FAIL=1 EMU_PARTIAL=1 ANDROID_EMULATOR_SETTLE_LIMIT=0.3
has "$dir/out" "the last call not taken: adb shell input keyevent 82"
[ ! -e "$dir/home/.android/avd/test.avd/snapshots" ] || fail "snapshot: a partial snapshot was left"
ok "snapshot: a device that refuses a key saves no snapshot"

fresh
run 0 run 'true' -- WD_KILL_EMU=1
has "$dir/out" "::error::android-emulator: the emulator process exited while the command ran; its last output:"
has "$dir/out" "emulator boot log line"
ok "run: an emulator that dies while the command runs is reported with its last output"

fresh
run 0 run 'true' -- EMU_STUCK=1 ANDROID_EMULATOR_STOP_LIMIT=0.3
has "$dir/out" "did not succeed in 0.3 seconds"
ok "run: an emulator still running after its kill is ended at ANDROID_EMULATOR_STOP_LIMIT and the run goes on"

# A command on the host that never ends, under a row of 0.1 minutes (6 seconds).
run 124 run 'true' -- WD_HANG=1 ROW_TIMEOUT=0.1
has "$dir/out" "row make test-x: 'bash $dir/watchdog.sh true' did not end in"
ok "run: a command on the host that never ends is ended with 124 and a line naming the target"

# --- usage and environment --------------------------------------------------

fresh
run 2 -- 
has "$dir/out" "usage: emulator.sh snapshot | run <command>"
run 2 run -- 
has "$dir/out" "usage: emulator.sh run <command>"
ok "usage: no command and no run command exit 2 with the usage line"

got=0
env -u INPUTS_API_LEVEL ANDROID_HOME="$sdk" HOME="$dir/home" bash "$here/emulator.sh" snapshot > "$dir/out" 2>&1 || got=$?
[ "$got" != 0 ] || fail "no API: the script did not fail"
has "$dir/out" "INPUTS_API_LEVEL is not set"
got=0
env -u ANDROID_HOME INPUTS_API_LEVEL=30 HOME="$dir/home" bash "$here/emulator.sh" snapshot > "$dir/out" 2>&1 || got=$?
[ "$got" != 0 ] || fail "no ANDROID_HOME: the script did not fail"
has "$dir/out" "ANDROID_HOME is not set"
ok "usage: a missing API or ANDROID_HOME stops the script with its name"

echo "emulator_test: all cases pass"
