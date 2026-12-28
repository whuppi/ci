#!/usr/bin/env bash
# Proves windows_emulator.sh offline, in a fake SDK with stubs for cygpath, sdkmanager,
# avdmanager, the emulator, adb and taskkill; HOME is a temporary folder. Covers:
#   install  the licences, then the five packages; a missing launcher is an error
#   run      the AVD is created only when missing; the snapshot flag for a cold
#            boot, a restored cache and a miss; one more cold boot when the first
#            hangs, and the error when that hangs too; a service that never
#            publishes only warns; the command runs as written and its status
#            is the script's; a call to a phone that never answers is ended
#            at its limit
#   kill     adb is asked to kill the emulator, and a failure is ignored
# Run by `make test-tools`.
set -euo pipefail
# The Command-line Tools version tool/versions.env pins: its avdmanager is the one used.
clt="$(sed -n 's/^ANDROID_CMDLINE_TOOLS_VERSION="\(.*\)"$/\1/p' "$(cd "$(dirname "$0")/../../.." && pwd)/tool/versions.env")"

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/home"
# A target ended at its limit shuts simulators down on a runner: no test reaches
# this machine's own.
mkdir -p "$dir/noxcrun"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/noxcrun/xcrun"
chmod +x "$dir/noxcrun/xcrun"
export PATH="$dir/noxcrun:$PATH"
avd_present=0 # 1: run leaves the AVD in the fresh home, as a restored cache would

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1"\n' > "$dir/bin/cygpath"
printf '#!/usr/bin/env bash\necho "taskkill $*" >> "$LOG"\n' > "$dir/bin/taskkill"
chmod +x "$dir/bin/cygpath" "$dir/bin/taskkill"

# make_sdk <name>: a fresh fake SDK at $dir/<name> and the stubs inside it.
make_sdk() {
  local s="$dir/$1"
  mkdir -p "$s/cmdline-tools/$clt/bin" "$s/cmdline-tools/$clt/lib" "$s/platform-tools" "$s/emulator"
  echo "not a program" > "$s/cmdline-tools/$clt/lib/sdkmanager-classpath.jar"
  printf '#!/usr/bin/env bash\necho "sdkmanager $*" >> "$LOG"\n' > "$s/cmdline-tools/$clt/bin/sdkmanager.bat"
  cat > "$s/cmdline-tools/$clt/bin/avdmanager.bat" <<'STUB'
#!/usr/bin/env bash
echo "avdmanager $*" >> "$LOG"
cat > /dev/null
mkdir -p "$HOME/.android/avd/test.avd"
STUB
  printf '#!/usr/bin/env bash\necho "emulator $*" >> "$LOG"\n' > "$s/emulator/emulator"
  # adb -s emulator-5554 <command...>; BOOT_MODE: ok, never, after-kill.
  cat > "$s/platform-tools/adb" <<'STUB'
#!/usr/bin/env bash
echo "adb $*" >> "$LOG"
case "$*" in *"${HANG:-no call}"*) sleep 30 ;; esac
case "$*" in
  *"emu kill"*) touch "$KILLED"; [ -z "${KILL_FAIL:-}" ] || exit 1 ;;
  *"getprop sys.boot_completed"*)
    case "${BOOT_MODE:-ok}" in
      ok) echo 1 ;;
      after-kill) [ ! -f "$KILLED" ] || echo 1 ;;
    esac ;;
  *"service check"*) [ -n "${NO_SERVICES:-}" ] || echo "Service $6: found" ;;
esac
exit 0
STUB
  chmod +x "$s/cmdline-tools/$clt/bin/sdkmanager.bat" "$s/cmdline-tools/$clt/bin/avdmanager.bat" "$s/emulator/emulator" "$s/platform-tools/adb"
}

# run <expected exit> <phase> [VAR=value...]: a fresh home, call log and killed-flag per
# run; output in $dir/out, calls in $dir/log. The SDK is $dir/sdk.
run() {
  local want="$1" phase="$2" got=0
  shift 2
  rm -rf "${dir:?}/home" "${dir:?}/killed"; mkdir -p "$dir/home"; : > "$dir/log"
  if [ "$avd_present" = 1 ]; then mkdir -p "$dir/home/.android/avd/test.avd"; fi
  # The row's time, from setup's start clock taken now: the command runs under it.
  printf 'export SETUP_START_CLOCK=%s\n' "$(perl -MTime::HiRes=time -e 'printf "%.3f\n", time')" > "$dir/setup-env.sh"
  rm -rf "${dir:?}/work"; mkdir -p "$dir/work"; : > "$dir/adb-server.log"
  cd "$dir/work"
  env ANDROID_ADB_LOG_PATH="$dir/adb-server.log" ANDROID_HOME="$dir/sdk" HOME="$dir/home" LOG="$dir/log" KILLED="$dir/killed" PATH="$dir/bin:$PATH" \
    INPUTS_API_LEVEL=30 INPUTS_COLD_BOOT=false AVD_RESTORED=false INPUTS_SCRIPT='echo script-ran' \
    ROW_MAKE=test-x ROW_TIMEOUT=5 ROW_RUN_RESERVE_LIMIT=0 INPUTS_ENV_FILE="$dir/setup-env.sh" \
    ANDROID_EMULATOR_RETRY_PAUSE=0 "$@" \
    bash "$here/windows_emulator.sh" "$phase" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$phase: exit $got, expected $want"; }
}

# --- install -------------------------------------------------------------

make_sdk sdk
run 0 install
printf 'sdkmanager --licenses\nsdkmanager --install build-tools;36.0.0 platform-tools platforms;android-30 emulator system-images;android-30;aosp_atd;x86_64\n' > "$dir/want"
cmp -s "$dir/log" "$dir/want" || { cat "$dir/log" >&2; fail "install: the sdkmanager calls differ"; }
ok "install: the licences, then the five packages, through the bin/ launcher"

run 0 install INPUTS_API_LEVEL=24
has "$dir/log" "sdkmanager --install build-tools;36.0.0 platform-tools platforms;android-24 emulator system-images;android-24;default;x86_64"
run 1 install INPUTS_API_LEVEL=20
has "$dir/out" "::error::android-emulator: no x86_64 system image for API level 20"
ok "install: API 24 installs the default image; a level with no image is an error"

rm "$dir/sdk/cmdline-tools/$clt/bin/sdkmanager.bat"
run 1 install
has "$dir/out" "::error::android-emulator: sdkmanager.bat not found under $dir/sdk/cmdline-tools"
ok "install: a missing launcher is an error that names the folder"

# --- run -----------------------------------------------------------------

make_sdk sdk
run 0 run
has "$dir/log" "avdmanager create avd --force -n test --package system-images;android-30;aosp_atd;x86_64"
has "$dir/out" "snapshot flag: <save quick-boot snapshot on kill>"
has "$dir/log" "emulator -port 5554 -avd test -no-window -noaudio -no-boot-anim"
grep -E "Emulator booted in [0-9]+s[.]" "$dir/out" >/dev/null || fail "no boot time line: $(cat "$dir/out")"
has "$dir/out" "script-ran"
has "$dir/log" "adb -s emulator-5554 shell input keyevent 82"
for s in window_animation_scale transition_animation_scale animator_duration_scale; do
  has "$dir/log" "adb -s emulator-5554 shell settings put global $s 0.0"
done
ok "run, a cache miss: the AVD is created, the emulator saves a snapshot on kill, the services are waited for, animations go off, the command runs"

run 0 run INPUTS_API_LEVEL=24
has "$dir/log" "avdmanager create avd --force -n test --package system-images;android-24;default;x86_64"
ok "run, API 24: the AVD is made from the default image"

run 0 install INPUTS_IMAGE=google_apis
has "$dir/log" "system-images;android-30;google_apis;x86_64"
run 0 run INPUTS_IMAGE=google_apis
has "$dir/log" "avdmanager create avd --force -n test --package system-images;android-30;google_apis;x86_64"
run 1 run INPUTS_FIREFOX_ANDROID=true
has "$dir/out" "::error::android-emulator: firefox-android is installed on Linux and macOS only"
hasnt "$dir/log" "emulator -port"
ok "run: INPUTS_IMAGE names the image of the install and the AVD; firefox-android is refused before anything boots"

avd_present=1
run 0 run AVD_RESTORED=true
hasnt "$dir/log" "avdmanager"
has "$dir/out" "snapshot flag: -no-snapshot-save"
has "$dir/log" "emulator -port 5554 -avd test -no-snapshot-save -no-window -noaudio -no-boot-anim"
ok "run, a cache hit: no AVD is created and the snapshot is resumed without being saved"

run 0 run AVD_RESTORED=true INPUTS_COLD_BOOT=true
has "$dir/out" "snapshot flag: -no-snapshot"
hasnt "$dir/out" "snapshot flag: -no-snapshot-save"
has "$dir/log" "emulator -port 5554 -avd test -no-snapshot -no-window -noaudio -no-boot-anim"
ok "run, cold-boot: the snapshot is ignored even on a cache hit"

# The first boot hangs: stopped, killed, booted once more with no snapshot.
run 0 run BOOT_MODE=after-kill ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "::warning::the emulator did not boot in 0.3s; booting once more, cold"
has "$dir/log" "adb -s emulator-5554 emu kill"
has "$dir/log" "taskkill //F //IM qemu-system-x86_64.exe"
has "$dir/log" "taskkill //F //IM emulator.exe"
[ "$(grep -c '^emulator ' "$dir/log")" = 2 ] || fail "run: two emulator launches expected"
grep -F 'emulator -port 5554 -avd test -no-snapshot -no-window' "$dir/log" >/dev/null || fail "run: the second boot is not cold"
grep -E "Emulator booted in [0-9]+s[.]" "$dir/out" >/dev/null || fail "no boot time line: $(cat "$dir/out")"
has "$dir/out" "script-ran"
ok "run, a hung first boot: the emulator is killed and booted once more, cold, and the command runs"

# Both boots hang.
run 1 run BOOT_MODE=never ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "::error::android-emulator: Emulator boot timeout, twice"
hasnt "$dir/out" "script-ran"
ok "run, two hung boots: the error, and the command never runs"

# A service that never publishes only warns.
run 0 run NO_SERVICES=1 ANDROID_EMULATOR_SERVICE_LIMIT=0.3
has "$dir/out" "::warning::service 'input' never published"
has "$dir/out" "::warning::service 'settings' never published"
has "$dir/out" "script-ran"
ok "run, a service that never publishes: a warning, and the command still runs"

# A phone that keeps a call for ever: a look for boot_completed counts as not yet, and
# a call that must work fails the phase.
SECONDS=0
run 1 run HANG=getprop ANDROID_EMULATOR_ADB_LIMIT=0.5 ANDROID_EMULATOR_BOOT_LIMIT=0.3
has "$dir/out" "::error::android-emulator: Emulator boot timeout, twice"
[ "$SECONDS" -lt 15 ] || fail "run: getprop was not ended at its limit ($SECONDS s)"
SECONDS=0
run 0 run HANG="service check" ANDROID_EMULATOR_ADB_LIMIT=0.5 ANDROID_EMULATOR_SERVICE_LIMIT=0.3
has "$dir/out" "::warning::service 'input' never published"
[ "$SECONDS" -lt 15 ] || fail "run: service check was not ended at its limit ($SECONDS s)"
for call in keyevent window_animation_scale transition_animation_scale animator_duration_scale; do
  SECONDS=0
  run 124 run HANG="$call" ANDROID_EMULATOR_ADB_LIMIT=0.5
  has "$dir/out" "did not end in 0.5 seconds"
  hasnt "$dir/out" "script-ran"
  [ "$SECONDS" -lt 15 ] || fail "run: $call was not ended at its limit ($SECONDS s)"
done
ok "run, a phone that never answers: each call is ended at ANDROID_EMULATOR_ADB_LIMIT"

# The command is parsed as written and its status is the script's status.
run 0 run INPUTS_SCRIPT='printf "%s\n" "a b"'
has "$dir/out" "a b"
run 5 run INPUTS_SCRIPT='exit 5'
ok "run: the command is parsed by bash -c, and its status is the script's"

drops="android-emulator: 'connection terminated' lines in the adb server's log after the phone had settled"
run 5 run INPUTS_SCRIPT='echo "emulator-5554: connection terminated: read failed" >> "$ANDROID_ADB_LOG_PATH"; exit 5'
has "$dir/out" "$drops: 1"
[ -s "$dir/work/test-results/android-adb-server.log" ] || fail "run: a failed command did not keep the adb server's log"
run 5 run INPUTS_SCRIPT='exit 5'
has "$dir/out" "$drops: 0"
run 0 run
if grep -F "$drops" "$dir/out" >/dev/null; then fail "run: a command that passed reported the adb server's log"; fi
ok "run: a command that fails says how many adb connections ended and keeps the server's log"

run 124 run INPUTS_SCRIPT='sleep 30' ROW_TIMEOUT=0.1
grep -F "row make test-x: 'bash -c sleep 30' did not end in" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "run: no line naming the target that never ends"; }
ok "run: a command that never ends is ended with 124 and a line naming the target"

# No avdmanager.
avd_present=0
rm "$dir/sdk/cmdline-tools/$clt/bin/avdmanager.bat"
run 1 run
has "$dir/out" "::error::android-emulator: Command-line Tools $clt gave no"
ok "run: a pinned avdmanager the install does not bring is an error that says so"

# --- kill and usage --------------------------------------------------------

make_sdk sdk
run 0 kill
[ "$(cat "$dir/log")" = "adb -s emulator-5554 emu kill" ] || { cat "$dir/log" >&2; fail "kill: the adb call differs"; }
run 0 kill KILL_FAIL=1
SECONDS=0
run 0 kill HANG="emu kill" ANDROID_EMULATOR_ADB_LIMIT=0.5
[ "$SECONDS" -lt 15 ] || fail "kill: the call was not ended at its limit ($SECONDS s)"
ok "kill: adb is asked to kill the emulator, and a failure or no answer is ignored"

got=0
bash "$here/windows_emulator.sh" > "$dir/out" 2>&1 || got=$?
[ "$got" = 2 ] || fail "no phase: exit $got, expected 2"
has "$dir/out" "usage: windows_emulator.sh install | run | kill"
ok "no phase: usage and exit 2"

echo "windows_emulator_test: all cases pass"
