#!/usr/bin/env bash
# Probe only: which way ro.hw_timeout_multiplier reaches an ATD phone, and how long it
# takes to boot with no accelerator.
# atd.sh <api>   on a hosted Linux runner: install the image, boot it with KVM with three
#                boot routes at once, then once with no accelerator and the property set
#                over adb as root.
set -uo pipefail

# It installs an SDK image and starts an emulator: on a runner only.
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "probe: refusing to run outside a GitHub runner (GITHUB_ACTIONS)" >&2
  exit 1
fi

api="$1"
sdk="${ANDROID_HOME:?}"
out="$PWD/probe-out"
mkdir -p "$out"
export ANDROID_AVD_HOME="$HOME/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
adb="$sdk/platform-tools/adb"
image="system-images;android-$api;aosp_atd;x86_64"

say() { echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/result.log"; }
note() { say "$*"; echo "::notice::probe api $api: $*"; }
getprop() { timeout 60 "$adb" shell getprop "$1" 2>/dev/null | tr -d '\r'; }

say "host: $(lscpu | sed -n 's/^Model name: *//p'), $(nproc) processors"
yes | "$sdk/cmdline-tools/latest/bin/sdkmanager" emulator platform-tools "$image" > "$out/sdk.log" 2>&1
say "sdkmanager exit $?"
echo no | "$sdk/cmdline-tools/latest/bin/avdmanager" create avd -f -n probe -k "$image" > "$out/avd.log" 2>&1 ||
  { note "no AVD was made: $(tail -n 2 "$out/avd.log" | tr '\n' ' ')"; exit 1; }
say "emulator: $("$sdk/emulator/emulator" -version 2>/dev/null | sed -n 1p)"

pid=""
start() { # <log> <flag>...
  local log="$1"
  shift
  "$sdk/emulator/emulator" -avd probe -port 5554 -no-window -no-audio -no-boot-anim -no-snapshot -wipe-data \
    -gpu swiftshader_indirect "$@" > "$log" 2>&1 &
  pid=$!
}
stop() {
  timeout 60 "$adb" emu kill > /dev/null 2>&1
  sleep 10
  kill -9 "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
}
until_true() { # <seconds> <command>...
  local end=$((SECONDS + $1))
  shift
  while [ "$SECONDS" -lt "$end" ]; do
    "$@" && return 0
    kill -0 "$pid" 2>/dev/null || return 2
    sleep 5
  done
  return 1
}
booted() { [ "$(getprop sys.boot_completed)" = 1 ]; }
shell_answers() { [ "$(timeout 30 "$adb" shell echo yes 2>/dev/null | tr -d '\r')" = yes ]; }

props() { # <label>
  note "$1: ro.hw_timeout_multiplier=[$(getprop ro.hw_timeout_multiplier)] ro.boot.hw_timeout_multiplier=[$(getprop ro.boot.hw_timeout_multiplier)] ro.build.type=[$(getprop ro.build.type)] processors=[$(timeout 60 "$adb" shell nproc 2>/dev/null | tr -d '\r')]"
  timeout 60 "$adb" shell getprop 2>/dev/null | grep -i 'timeout_multiplier' | tee -a "$out/result.log"
}

# --- with KVM: which route lands, each with a value of its own ---
sudo chmod 666 /dev/kvm
start "$out/emulator-kvm.log" -prop ro.hw_timeout_multiplier=11 -prop qemu.hw_timeout_multiplier=12 \
  -append-userspace-opt androidboot.hw_timeout_multiplier=13
t=$SECONDS
if until_true 900 booted; then
  say "kvm boot: $((SECONDS - t)) s"
  props "boot flags"
  say "init files that name the property:"
  timeout 120 "$adb" shell 'grep -r hw_timeout_multiplier /init*.rc /system/etc/init /system_ext/etc/init /vendor/etc/init /product/etc/init 2>/dev/null' | tee -a "$out/result.log"
  say "framework.jar names it $(timeout 120 "$adb" exec-out cat /system/framework/framework.jar > "$out/framework.jar" 2>/dev/null; unzip -p "$out/framework.jar" 'classes*.dex' 2>/dev/null | grep -a -o ro.hw_timeout_multiplier | grep -c .) times"
  rm -f "$out/framework.jar"
  say "adb root: $(timeout 60 "$adb" root 2>&1 | tr '\n' ' ')"
  until_true 120 shell_answers
  say "setprop: exit $(timeout 60 "$adb" shell 'setprop ro.hw_timeout_multiplier 10; echo $?' 2>&1 | tr '\n' ' ')"
  timeout 60 "$adb" shell 'stop; sleep 5; setprop sys.boot_completed 0; start'
  t=$SECONDS
  until_true 900 booted
  say "framework restart: exit $? after $((SECONDS - t)) s"
  props "after adb root, setprop and a framework restart"
else
  note "kvm boot did not complete: $(tail -n 3 "$out/emulator-kvm.log" | tr '\n' ' ')"
fi
grep -i 'unexpected .-prop\|vCPU\|virtual cores' "$out/emulator-kvm.log" | tee -a "$out/result.log"
stop

# --- with no accelerator: the row's case ---
# the emulator refuses software emulation without it (emulator.sh of android-emulator)
export ANDROID_I_WANT_MY_TCG=yes
start "$out/emulator-off.log" -accel off -cores 2
t=$SECONDS
if until_true 900 shell_answers; then
  say "no accelerator: a shell answered after $((SECONDS - t)) s"
  say "adb root: $(timeout 120 "$adb" root 2>&1 | tr '\n' ' ')"
  until_true 300 shell_answers
  zygote="$(getprop init.svc.zygote)"
  say "at the time of the setprop, init.svc.zygote=[$zygote]"
  say "setprop: exit $(timeout 60 "$adb" shell 'setprop ro.hw_timeout_multiplier 10; echo $?' 2>&1 | tr '\n' ' ')"
  # a zygote that is up has read the property already, so the framework starts again
  if [ -n "$zygote" ]; then timeout 120 "$adb" shell 'stop; start'; say "the framework was started again"; fi
  until_true 2400 booted
  note "no accelerator: boot_completed exit $? after $((SECONDS - t)) s from the emulator's start"
  props "no accelerator"
  s=$SECONDS
  say "settings answers: [$(timeout 600 "$adb" shell settings get global device_provisioned 2>&1 | tr '\n' ' ')] after $((SECONDS - s)) s"
  timeout 300 "$adb" logcat -d -b all > "$out/logcat-off.log" 2>&1
  note "no accelerator: 'Blocked in handler' $(grep -a -c 'watchdog: Blocked in handler' "$out/logcat-off.log") times, system_server ended $(grep -a -c 'Exit zygote because system server' "$out/logcat-off.log") times, 'am_crash' of system_server $(grep -a -c 'am_crash: \[[0-9]*,0,system_server' "$out/logcat-off.log") times"
else
  note "no accelerator: no shell answered: $(tail -n 3 "$out/emulator-off.log" | tr '\n' ' ')"
fi
grep -i 'vCPU\|virtual cores' "$out/emulator-off.log" | tee -a "$out/result.log"
stop
exit 0
