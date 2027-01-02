#!/usr/bin/env bash
# Tests: emulator.sh android_emulator_limits.sh settle.sh
# Proves emulator.sh offline. Stubs of adb, the emulator and avdmanager stand in
# a fake SDK, HOME and the temporary folder are the test's own, and a stub takes
# the place of the teardown watchdog. Covers:
#   snapshot  the AVD is created, the emulator boots cold with no snapshot flag,
#             the kill saves default_boot; an emulator that never settles saves
#             nothing and leaves no partial snapshot
#   run       the AVD is created only when missing; the launch flags; the order
#             of unlock, animations, command and kill; the command's status is
#             the script's; one more cold boot when a resumed snapshot does not
#             settle, and the errors when that fails too, when input is refused
#             and when the emulator dies while the command runs
#             the browser's proof before the command and its report after a failure;
#             the watch of its screens beside the command, ended before the stop
#   usage     missing arguments and missing environment
# Run by `make test-tools`.
set -euo pipefail
# The Command-line Tools version tool/versions.env pins: its avdmanager is the one used.
clt="$(sed -n 's/^ANDROID_CMDLINE_TOOLS_VERSION="\(.*\)"$/\1/p' "$(cd "$(dirname "$0")/../../.." && pwd)/tool/versions.env")"

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
# A target ended at its limit shuts simulators down on a runner: no test reaches
# this machine's own.
mkdir -p "$dir/noxcrun"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/noxcrun/xcrun"
chmod +x "$dir/noxcrun/xcrun"
export PATH="$dir/noxcrun:$PATH"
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
  *"emu kill"*)
    for p in "$STATE/watch.pid" "$STATE/watch-child.pid"; do
      if [ -s "$p" ] && kill -0 "$(cat "$p")" 2>/dev/null; then echo "the watch outlived the command" >> "$LOG"; fi
    done
    touch "$STATE/kill" ;;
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
  *"input keyevent"*) [ -z "${PREPARE_FAIL:-}" ] || exit 1 ;;
  *"am wait-for-broadcast-idle"*) [ -z "${BROADCASTS_BUSY:-}" ] || exec sleep 30
    # BROADCASTS_FAIL: that many calls end with an error of their own first.
    if [ "$(cat "$STATE/idle-calls" 2>/dev/null | wc -l | tr -d ' ')" -lt "${BROADCASTS_FAIL:-0}" ]; then echo x >> "$STATE/idle-calls"; echo "cmd: Failure calling service activity" >&2; exit 20; fi ;;
  *"dumpsys window"*) if [ -n "${NO_FOCUS:-}" ]; then printf '  mCurrentFocus=null\r\n'; else printf '  mCurrentFocus=Window{1 u0 Home}\r\n'; fi ;;
  *"shell uptime"*) printf 'load average: 9.00, 8.00, 7.00\r\n' ;;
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
echo "12:00:01 emulator-5554: connection terminated: read failed" >> "$ANDROID_ADB_LOG_PATH"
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
env | grep '^ANDROID_EMULATOR_' > "$STATE/env"
if [ -n "${WD_AWAITS_WATCH:-}" ]; then
  until [ -s "$STATE/watch-child.pid" ]; do sleep 0.05; done
  kill -0 "$(cat "$STATE/watch.pid")" && echo "the watch runs" >> "$LOG"
fi
if [ -n "${WD_DROPS:-}" ]; then echo "12:00:02 emulator-5554: connection terminated: read failed" >> "$ANDROID_ADB_LOG_PATH"; fi
if [ -n "${WD_HANG:-}" ]; then sleep 30; fi
if [ -n "${WD_KILL_EMU:-}" ]; then kill -9 "$(cat "$ANDROID_EMULATOR_TMP/emulator.pid")"; sleep 0.1; fi
exit "${CMD_EXIT:-0}"
STUB
# The browser's proof and report: logs which was asked for, exits PAGE_EXIT.
cat > "$dir/browser_page.sh" <<'STUB'
#!/usr/bin/env bash
echo "browser_page $1" >> "$LOG"
if [ "$1" = watch ]; then
  mkdir -p test-results
  echo picture > test-results/android-browser-screen-000001.png
  echo half > test-results/.android-browser.part
  echo $$ > "$STATE/watch.pid"
  [ -z "${WATCH_FAILS:-}" ] || exit 1
  [ -z "${WATCH_STUBBORN:-}" ] || trap '' TERM
  # A child of its own, as the real watch has its adb call and its sleep.
  sleep 120 &
  echo $! > "$STATE/watch-child.pid"
  while :; do sleep 0.1; done
fi
exit "${PAGE_EXIT:-0}"
STUB
chmod +x "$sdk/platform-tools/adb" "$sdk/emulator/emulator" "$sdk/cmdline-tools/$clt/bin/avdmanager" "$dir/watchdog.sh"

# fresh: a new home, temporary folder and call log.
fresh() {
  rm -rf "${dir:?}/home" "${dir:?}/tmp" "${dir:?}/state" "${dir:?}/work"
  mkdir -p "$dir/home" "$dir/tmp" "$dir/state" "$dir/work"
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
  # Through a pipe, as a step's output is read: it ends when no process holds it.
  set +e
  (cd "$dir/work" && env ANDROID_HOME="$sdk" INPUTS_API_LEVEL=30 HOME="$dir/home" ANDROID_EMULATOR_TMP="$dir/tmp" STATE="$dir/state" LOG="$dir/log" \
    ANDROID_EMULATOR_WATCHDOG="$dir/watchdog.sh" ANDROID_EMULATOR_BROWSER_PAGE="$dir/browser_page.sh" \
    ROW_MAKE=test-x ROW_TIMEOUT=5 ROW_RUN_RESERVE_LIMIT=0 INPUTS_ENV_FILE="$dir/setup-env.sh" \
    ANDROID_ADB_LOG_PATH="$dir/state/adb-server.log" INPUTS_REPORT_JSON=test-results/x.json "$@" \
    bash "$here/emulator.sh" ${args[@]+"${args[@]}"}) 2>&1 | cat > "$dir/out"
  got=${PIPESTATUS[0]}
  set -e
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
grep -E "the settings command did not answer in what was left of the 0\.3 s for the settling: 'settings_probe' did not succeed in [0-9.]+ seconds" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the settings step is not named with the time left"; }

# The services take their first 8 looks (about 1 s here) of one 6 s window; the
# settings step must then be waited for with only the time left, so its expiry
# line shows less than the whole window, not the full 6 s a window of its own
# would show.
fresh
run 1 snapshot -- SERVICE_SLOW=8 NO_SETTINGS=1 EMU_PARTIAL=1 ANDROID_EMULATOR_SETTLE_LIMIT=6 ANDROID_EMULATOR_SETTLE_PAUSE=0.1
left="$(sed -n "s/^::error::the settings command did not answer in what was left of the 6 s for the settling: 'settings_probe' did not succeed in \([0-9.]*\) seconds$/\1/p" "$dir/out")"
{ [ -n "$left" ] && awk -v l="$left" 'BEGIN { exit !(l > 1 && l < 5.5) }'; } || { cat "$dir/out" >&2; fail "the settings step did not get only the time left: '$left'"; }
ok "a services step that eats most of the window leaves the settings step only the rest"
ok "snapshot: a device with no settings service settles, and one whose settings command gives no answer does not"

# Level 37.0 has no boot animation service when started with -no-boot-anim:
# an empty property is "over" (the success case above, BOOTANIM=none); one that
# says running is not.
fresh
run 1 snapshot -- BOOTANIM=running EMU_PARTIAL=1 ANDROID_EMULATOR_SETTLE_LIMIT=0.3
grep -E "the package manager did not answer in what was left of the [0-9.]+ s for the settling: 'package_probe' did not succeed in [0-9.]+ seconds" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the package manager step is not named with the time left"; }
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

# android-accel: none boots with no accelerator and waits by the software limits.
: > "$dir/log"
run 0 run 'true' -- SNAP_FLAG=-no-snapshot INPUTS_ACCEL=none
has "$dir/log" "emulator -port 5554 -avd test -accel off -cores 1 -no-snapshot -gpu swiftshader_indirect"
: > "$dir/log"
run 1 run 'true' -- SNAP_FLAG= INPUTS_ACCEL=kvm
has "$dir/out" "accel is empty or 'none', not 'kvm'"
hasnt "$dir/log" "emulator -port"
# Every software limit is in force in the command, and a caller's own limit stands.
run 0 run 'true' -- SNAP_FLAG=-no-snapshot INPUTS_ACCEL=none \
  ANDROID_EMULATOR_SOFTWARE_BOOT_LIMIT=1801 ANDROID_EMULATOR_SOFTWARE_ADB_LIMIT=301 \
  ANDROID_EMULATOR_SOFTWARE_SETTLE_LIMIT=1802 ANDROID_EMULATOR_SOFTWARE_IDLE_LIMIT=1803 \
  ANDROID_EMULATOR_SOFTWARE_PAGE_LIMIT=1804 ANDROID_EMULATOR_PAGE_LIMIT=7
for limit in BOOT_LIMIT=1801 ADB_LIMIT=301 SETTLE_LIMIT=1802 IDLE_LIMIT=1803 PAGE_LIMIT=7; do
  has "$dir/state/env" "ANDROID_EMULATOR_$limit"
done
run 0 run 'true' -- SNAP_FLAG=-no-snapshot
hasnt "$dir/state/env" "ANDROID_EMULATOR_BOOT_LIMIT=1800"
ok "run: accel none launches with -accel off and the software limits; another value is refused before any launch"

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

# The browser's page is proved after the install and before the command. A page
# that does not load stops the emulator, and the command never runs. A command
# that fails gets the browser's report while the phone is up, and keeps its status.
# The watch of the screens starts with the command, in no order between the two.
fresh
run 3 run 'true' -- INPUTS_FIREFOX_ANDROID=true CMD_EXIT=3 ANDROID_EMULATOR_INSTALL_FIREFOX="$dir/install_firefox.sh"
grep -E '^(adb .*emu kill|install_firefox|browser_page (prove|report)|watchdog)' "$dir/log" | sed 's/^adb -s emulator-5554 //' > "$dir/steps"
printf 'install_firefox\nbrowser_page prove\nwatchdog true [report=test-results/x.json]\nbrowser_page report\nemu kill\n' > "$dir/want"
cmp -s "$dir/steps" "$dir/want" || { diff "$dir/want" "$dir/steps" >&2 || true; fail "run: the browser's proof and report are not around the command"; }
fresh
run 0 run 'true' --
hasnt "$dir/log" "browser_page report"
fresh
run 1 run 'true' -- PAGE_EXIT=1
has "$dir/log" "browser_page prove"
has "$dir/log" "adb -s emulator-5554 emu kill"
hasnt "$dir/log" "watchdog"
ok "run: the browser's page is proved before the command, a page that does not load stops the run, and a failed command gets the browser's report"

# A failed row says how often adb lost the phone after it had settled. The stubs
# write such a line when the emulator starts, which is never counted.
drops="android-emulator: 'connection terminated' lines in the adb server's log after"
fresh
run 3 run 'true' -- CMD_EXIT=3 WD_DROPS=1
has "$dir/out" "$drops the phone had settled: 1"
[ -s "$dir/work/test-results/android-adb-server.log" ] || fail "run: a failed row did not keep the adb server's log"
fresh
run 3 run 'true' -- CMD_EXIT=3
has "$dir/out" "$drops the phone had settled: 0"
fresh
run 1 run 'true' -- PAGE_EXIT=1
has "$dir/out" "$drops the phone had settled: 0"
fresh
run 1 run 'true' -- PREPARE_FAIL=1
has "$dir/out" "$drops the phone had settled: 0"
fresh
run 1 run 'true' -- SNAP_FLAG=-no-snapshot BOOT_MODE=never ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "$drops the emulator was started: "
fresh
run 0 run 'true' -- WD_DROPS=1
hasnt "$dir/out" "connection terminated"
[ ! -e "$dir/work/test-results/android-adb-server.log" ] || fail "run: a row that passed left the adb server's log"
ok "run: a row that fails at any step says how many adb connections ended, and keeps the server's log; a row that passes does neither"

# The screens of the browser are watched only while the command runs. Whatever
# the watch does, the command's status is the result, and the watch and its
# child are gone before the emulator is stopped.
screen="$dir/work/test-results/android-browser-screen-000001.png"
fresh
run 0 run 'true' -- WD_AWAITS_WATCH=1
has "$dir/log" "the watch runs"
hasnt "$dir/log" "the watch outlived the command"
[ ! -e "$screen" ] || fail "run: a command that succeeded left the screens"
awk '/browser_page prove/ { p = NR } /browser_page watch/ { w = NR } /emu kill/ { k = NR } END { exit !(p < w && w < k) }' "$dir/log" \
  || fail "run: the watch is not between the proof and the stop: $(cat "$dir/log")"
fresh
run 3 run 'true' -- WD_AWAITS_WATCH=1 CMD_EXIT=3
hasnt "$dir/log" "the watch outlived the command"
[ -s "$screen" ] || fail "run: a command that failed lost its screens"
[ ! -e "$dir/work/test-results/.android-browser.part" ] || fail "run: half of a picture was left"
fresh
run 3 run 'true' -- WATCH_FAILS=1 CMD_EXIT=3
fresh
run 0 run 'true' -- WATCH_FAILS=1
ok "run: the screens are watched while the command runs, kept only when it failed, and the result is the command's"

fresh
run 0 run 'true' -- WD_AWAITS_WATCH=1 WATCH_STUBBORN=1 ANDROID_EMULATOR_WATCH_STOP_LIMIT=0.3
has "$dir/out" "android-emulator: the watch of the browser: 'watch_gone' did not succeed in 0.3 seconds"
hasnt "$dir/log" "the watch outlived the command"
ok "run: a watch that ignores its end is killed at ANDROID_EMULATOR_WATCH_STOP_LIMIT, and the result stays the command's"

# A step ends when nothing holds its output any more. The watch's child lives two
# minutes when nobody ends it, and run reads the output to its end.
fresh
started=$SECONDS
run 0 run 'true' -- WD_AWAITS_WATCH=1
[ $((SECONDS - started)) -lt 60 ] || fail "run: the step's output was held open after the run"
if kill -0 "$(cat "$dir/state/watch-child.pid")" 2>/dev/null; then fail "run: the watch's child outlived the run"; fi
ok "run: nothing of the watch holds the step's output open"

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

fresh
run 1 run 'true' -- PREPARE_FAIL=1
has "$dir/out" "::error::android-emulator: the emulator rejected input or settings after settling"
hasnt "$dir/log" "watchdog"
has "$dir/log" "adb -s emulator-5554 emu kill"
has "$dir/out" "host load: "
has "$dir/out" "mCurrentFocus=Window{1 u0 Home}"
has "$dir/out" "device load: load average: 9.00, 8.00, 7.00"
has "$dir/out" "emulator boot log line"
ok "run: input refused after settling is an error that prints the load, the focused window and the emulator's log; the command never runs"

fresh
run 0 run 'true' --
grep -E 'wait-for-broadcast-idle|dumpsys window|input keyevent' "$dir/log" | sed 's/^adb -s emulator-5554 shell //' > "$dir/steps"
printf 'am wait-for-broadcast-idle\ndumpsys window\ninput keyevent 82\n' > "$dir/want"
cmp -s "$dir/steps" "$dir/want" || { diff "$dir/want" "$dir/steps" >&2 || true; fail "run: input is not sent after the broadcasts are idle and a window has the focus"; }
ok "run: the first input is sent after the broadcasts are idle and a window has the focus"

fresh
run 0 run 'true' -- INPUTS_API_LEVEL=25
hasnt "$dir/log" "wait-for-broadcast-idle"
has "$dir/log" "dumpsys window"
ok "run: a level without am wait-for-broadcast-idle waits for the focused window alone"

fresh
run 1 run 'true' -- BROADCASTS_BUSY=1 ANDROID_EMULATOR_IDLE_LIMIT=1
has "$dir/out" "::error::android-emulator: the broadcasts of the boot were not delivered"
hasnt "$dir/log" "input keyevent"
hasnt "$dir/log" "watchdog"
ok "run: broadcasts that never go idle fail by name at ANDROID_EMULATOR_IDLE_LIMIT, before any input"

# A call that ends with an error is asked again until the deadline, and what it said is kept.
fresh
rm -f "$dir/state/idle-calls"
run 0 run 'true' -- BROADCASTS_FAIL=2 ANDROID_EMULATOR_SETTLE_PAUSE=0.1
has "$dir/out" "am wait-for-broadcast-idle ended with 20: cmd: Failure calling service activity"
has "$dir/out" "it is asked again"
has "$dir/out" "broadcasts idle after"
fresh
rm -f "$dir/state/idle-calls"
run 1 run 'true' -- BROADCASTS_FAIL=1000 ANDROID_EMULATOR_IDLE_LIMIT=3 ANDROID_EMULATOR_SETTLE_PAUSE=0.1
has "$dir/out" "seconds of the 3 given"
has "$dir/out" "the last answer ended with 20: cmd: Failure calling service activity"
hasnt "$dir/log" "input keyevent"
ok "run: an am that fails is asked again within the limit, and the error names the time taken and its last words"

# With no accelerator every boot is cold, so a phone that does not settle is not booted again.
fresh
: > "$dir/log"
run 1 run 'true' -- SNAP_FLAG=-no-snapshot INPUTS_ACCEL=none BOOT_MODE=never ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "::error::android-emulator: the emulator did not settle; with no accelerator the boot was cold already"
hasnt "$dir/out" "booting once more"
[ "$(grep -c '^emulator -port' "$dir/log")" = 1 ] || fail "the phone was booted $(grep -c '^emulator -port' "$dir/log") times"
ok "run: accel none boots once; a phone that does not settle is an error with no second boot"

# What the settling was given is in the words of its failure.
fresh
run 1 run 'true' -- SNAP_FLAG=-no-snapshot NO_SETTINGS=1 ANDROID_EMULATOR_SETTLE_LIMIT=0.5
has "$dir/out" "the settings command did not answer in what was left of the 0.5 s for the settling"
ok "run: a settle step that ran out says how long the settling was given in all"

fresh
run 1 run 'true' -- NO_FOCUS=1 ANDROID_EMULATOR_FOCUS_LIMIT=0.3
has "$dir/out" "::error::android-emulator: no window took the input focus"
has "$dir/out" "mCurrentFocus=null"
hasnt "$dir/log" "input keyevent"
ok "run: no focused window fails by name at ANDROID_EMULATOR_FOCUS_LIMIT, before any input"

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
