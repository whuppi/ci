#!/usr/bin/env bash
# Proves the key check of guest_macos_setup.sh offline: --check passes the keys the guest
# serves, names the caches it leaves out, and refuses every other key by its name.
# A row with every key of the real tool/row_keys.txt at its default must pass, so a new
# key that is on by default and that the script does not know shows here.
# Run by `make test-tools`.
set -euo pipefail

real="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$real/../../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The script runs in a copy of its tree with the real key list. A list from before the
# one key `cache` still has the keys that it replaced, and is read without them.
here="$dir/actions/capabilities/macos-vm"
mkdir -p "$here" "$dir/tool/ci" "$dir/actions/hardware"
cp "$real/guest_macos_setup.sh" "$here/"
# The check of the system is a stub that writes down what it was asked; check_label_test.sh
# proves the check itself.
printf 'echo "check_label ${ROW_LABEL:-} ${ROW_VIRTUAL_MAC:-}" >> "$CALLS"\nexit "${LABEL_EXIT:-0}"\n' > "$dir/actions/hardware/check_label.sh"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$root/tool/ci/guard_lib.sh" "$dir/tool/ci/"
keys="$dir/tool/row_keys.txt"
if grep -E '^[+]?cache([[:space:]]|$)' "$root/tool/row_keys.txt" > /dev/null; then
  cp "$root/tool/row_keys.txt" "$keys"
else
  grep -vE '^[+]?(cache-save|cache-backend|rust-cache|rust-cache-save|rust-ghcr-target|rust-engine-key|rust-engine-glob|rust-vendor-root|registry-cache-fresh|registry-cache-missing|pods-cache.*|stage-key)([[:space:]]|$)' \
    "$root/tool/row_keys.txt" > "$keys"
  printf '+cache\tauto\n' >> "$keys"
fi
# No key of this shell's environment reaches the script.
for name in ${!ROW_@}; do unset "$name"; done

# check <expected exit> <text of the output> [VAR=value...]
check() {
  local want="$1" text="$2" got=0 out
  shift 2
  out="$(env "$@" bash "$here/guest_macos_setup.sh" --check 2>&1)" || got=$?
  [ "$got" = "$want" ] || fail "exit $got, expected $want, for $*: $out"
  case "$out" in *"$text"*) ;; *) fail "the output for $* lacks '$text': $out" ;; esac
}

check 0 "no cache is restored or saved in the machine, the row builds from nothing: cache" ROW_MAKE=probe
ok "every key of the real list at its default passes, and the one cache key is named in a line"
defaults=(ROW_MAKE=probe)
while IFS=$'\t' read -r key default; do
  case "$key" in "" | "#"* | make) continue ;; esac
  defaults+=("ROW_$(printf '%s' "${key#+}" | tr 'a-z-' 'A-Z_')=$default")
done < "$keys"
check 0 "" "${defaults[@]}"
ok "the same row passes with every key written out, as actions/row-setup gives them"
check 0 "" ROW_LABEL=macos-26 ROW_VIRTUAL_MAC=mac-26 ROW_MACOS_VM=arm64 ROW_MACOS_VM_SYSTEM=26 ROW_SCREEN=login
printf 'macos-vm\n' >> "$keys"
check 0 "" ROW_LABEL=macos-26 ROW_VIRTUAL_MAC=mac-26 ROW_MACOS_VM=arm64
ok "the keys that choose the machine pass"
printf 'new-key\ton\n' >> "$keys"
check 1 "do not work inside the macOS machine: new-key" ROW_MAKE=probe
check 0 "" ROW_NEW_KEY=false
ok "a new key that is on by default is refused by name until the script knows it"
grep -v '^new-key' "$keys" > "$keys.part"
mv "$keys.part" "$keys"
check 0 "" ROW_FVM_FLOOR=true ROW_JAVA=true ROW_CHROME=115 ROW_FIREFOX=true ROW_SAFARI=true ROW_FAT_VOLUME=fat ROW_IOS_SIMULATOR=true
ok "the keys the guest serves pass"
check 0 "" ROW_ANDROID_EMULATOR=true ROW_HW_ACCEL=true ROW_API_LEVEL=30 ROW_ANDROID_EMULATOR_IMAGE=google_apis ROW_ANDROID_EMULATOR_FIREFOX=true
ok "the keys of a phone, which the host serves, pass"
check 0 "gradle-cache" ROW_GRADLE_CACHE=true
check 0 "registry-cache" ROW_REGISTRY_CACHE=pana
ok "a cache is named in a line and passes"
check 0 "headless-display is a Linux key, ignored on macOS" ROW_HEADLESS_DISPLAY=true
check 1 "linux-vm" ROW_LINUX_VM=ubuntu-20.04
check 1 "do not work inside the macOS machine: x86sim" ROW_X86SIM=true
ok "a key the guest cannot serve is refused by name"
check 0 "" ROW_HEADLESS_DISPLAY=false ROW_ANDROID_EMULATOR=false
ok "a key that says false is not asked for"

# --- the phone's shared cache ----------------------------------------------
# The setup itself, for a row with an iOS simulator and nothing else: the scripts of the
# simulator's capability and the programs of a Mac are stubs that write their words down.
phone="$dir/actions/capabilities/ios-simulator"
mkdir -p "$phone" "$dir/bin" "$dir/work"
cp "$root/tool/versions.env" "$dir/tool/"
for name in wait_simulator prove_safari_page lost_page; do printf 'echo "%s $*" >> "$CALLS"\n' "$name" > "$phone/$name.sh"; done
printf 'printf "udid=U-1\\nversion=27.2\\ndeveloper_dir=/Xcode\\n" >> "$RESULT_FILE"\n' > "$phone/install_runtime.sh"
printf 'echo "udid=${NAMED:-U-1}" >> "$RESULT_FILE"\n' > "$phone/name_device.sh"
printf '#!/bin/sh\ncase "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac\n' > "$dir/bin/uname"
printf '#!/bin/sh\nexit 0\n' > "$dir/bin/ls"
printf '#!/bin/sh\nexit 0\n' > "$dir/bin/pod"
cat > "$dir/bin/xcrun" <<'STUB'
#!/bin/sh
echo "xcrun $*" >> "$CALLS"
case "$*" in
  "simctl list -j devices")
    echo '{"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-26-0": [{"udid": "U-0"}], "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [{"udid": "U-1"}]}}' ;;
  "simctl runtime dyld_shared_cache update"*) sleep "${CACHE_SLEEP:-0}"; exit "${CACHE_EXIT:-0}" ;;
esac
STUB
# sudo runs what it is asked, less chown, which only writes its words down.
cat > "$dir/bin/sudo" <<'STUB'
#!/bin/sh
echo "sudo $*" >> "$CALLS"
[ "$1" != chown ] || exit "${CHOWN_EXIT:-0}"
exec "$@"
STUB
printf '#!/bin/sh\necho "safaridriver $*" >> "$CALLS"\n' > "$dir/bin/safaridriver"
printf '#!/bin/sh\necho "clang $*" >> "$CALLS"\nexit "${CLANG_EXIT:-0}"\n' > "$dir/bin/clang"
# ASSISTANT_OF: the id of the user a setup assistant runs as; `pgrep -u` finds it for that
# user alone, and pgrep with no user finds anyone's. The test never asks this machine.
printf '#!/bin/sh\necho "pgrep $*" >> "$CALLS"\n[ -n "${ASSISTANT_OF:-}" ] || exit 1\n[ "$1" != -u ] || [ "$2" = "$ASSISTANT_OF" ]\n' > "$dir/bin/pgrep"
printf '#!/bin/sh\necho "pkill $*" >> "$CALLS"\n' > "$dir/bin/pkill"
printf '#!/bin/sh\necho plistbuddy >> "$CALLS"\n' > "$dir/bin/plistbuddy"
mkdir -p "$dir/home"
chmod +x "$dir"/bin/*
# setup <expected exit> <text of the output> [VAR=value...]
setup() {
  local want="$1" text="$2" got=0 out
  shift 2
  : > "$dir/calls"
  out="$(cd "$dir/work" && env PATH="$dir/bin:$PATH" CALLS="$dir/calls" HOME="$dir/home" MACOS_VM_GUEST_DIR="$dir/state" \
    ROW_FVM=false MACOS_VM_IMAGE_SDK="$dir/image-sdk" MACOS_VM_PLISTBUDDY="$dir/bin/plistbuddy" "$@" bash "$here/guest_macos_setup.sh" 2>&1)" || got=$?
  [ "$got" = "$want" ] || fail "the setup ended with $got, expected $want, for $*: $out"
  case "$out" in *"$text"*) ;; *) fail "the setup's output for $* lacks '$text': $out" ;; esac
}
setup 0 "guest setup done" ROW_IOS_SIMULATOR=true
[ "$(grep -n -E 'dyld_shared_cache update com.apple.CoreSimulator.SimRuntime.iOS-27-2|^wait_simulator U-1 27.2' "$dir/calls" | cut -d: -f2 | cut -d' ' -f1 | tr '\n' ' ')" = "xcrun wait_simulator " ] ||
  fail "the cache of the device's own runtime was not built before the phone's boot: $(cat "$dir/calls")"
ok "the shared cache of the runtime the device is in is built before the phone boots"
setup 1 "the shared cache of com.apple.CoreSimulator.SimRuntime.iOS-27-2 was not built" ROW_IOS_SIMULATOR=true CACHE_EXIT=1
setup 1 "was not built" ROW_IOS_SIMULATOR=true CACHE_SLEEP=30 MACOS_VM_PHONE_CACHE_LIMIT=1
if grep wait_simulator "$dir/calls" > /dev/null; then fail "the phone was booted without its cache"; fi
setup 1 "the device U-9 is in no runtime" ROW_IOS_SIMULATOR=true NAMED=U-9
ok "a cache that fails or hangs, and a device in no runtime, are red before the phone boots"

# --- the image's Android SDK and Safari's driver -----------------------------
setup 0 "this image has no Android SDK"
if grep ANDROID_HOME "$dir/state/env.sh" > /dev/null; then fail "ANDROID_HOME is set with no SDK"; fi
ok "an image with no Android SDK is no error, and a line says so"
mkdir -p "$dir/image-sdk/platforms"
setup 0 "the image's Android SDK, in $dir/home/android-sdk"
[ -d "$dir/home/android-sdk/platforms" ] && [ ! -e "$dir/image-sdk" ] || fail "the SDK was not moved"
grep -F "sudo chown -R $(id -un) $dir/home/android-sdk" "$dir/calls" > /dev/null || fail "the SDK was not handed to the user: $(cat "$dir/calls")"
for line in 'export ANDROID_HOME="$HOME/android-sdk"' 'export ANDROID_SDK_ROOT="$ANDROID_HOME"' '$ANDROID_HOME/platform-tools:'; do
  grep -F "$line" "$dir/state/env.sh" > /dev/null || fail "env.sh lacks $line: $(cat "$dir/state/env.sh")"
done
ok "the image's Android SDK is moved to the row's user, and the row's env names it"
rm -rf "${dir:?}/home/android-sdk"
mkdir -p "$dir/image-sdk"
setup 1 "could not be handed to the row's user" CHOWN_EXIT=1
ok "an SDK that cannot be handed over is red"
rm -rf "${dir:?}/home/android-sdk" "${dir:?}/image-sdk"
setup 0 "guest setup done" ROW_SAFARI=true
[ "$(grep -E '^(clang|safaridriver --enable|plistbuddy)' "$dir/calls" | cut -d' ' -f1 | tr '\n' ' ')" = "safaridriver clang plistbuddy " ] ||
  fail "the launcher was not built after the driver was allowed: $(cat "$dir/calls")"
grep -F -- "-o $dir/state/safari_launch " "$dir/calls" > /dev/null || fail "the launcher was built elsewhere: $(cat "$dir/calls")"
for line in "export SAFARI_EXECUTABLE=$dir/state/safari_launch" 'export SAFARI_LAUNCH_LIMIT=120'; do
  grep -F "$line" "$dir/state/env.sh" > /dev/null || fail "env.sh lacks $line: $(cat "$dir/state/env.sh")"
done
setup 0 "guest setup done" ROW_SAFARI=true MACOS_VM_SAFARI_LISTEN_LIMIT=7
grep -F 'export SAFARI_LAUNCH_LIMIT=7' "$dir/state/env.sh" > /dev/null || fail "a set limit did not reach the row"
setup 1 "" ROW_SAFARI=true CLANG_EXIT=1
if grep plistbuddy "$dir/calls" > /dev/null; then fail "the setup went on with no launcher"; fi
ok "a row with Safari gets the launcher as the driver it starts, and a build that fails ends the setup"
setup 0 "guest setup done"
if grep pkill "$dir/calls" > /dev/null; then fail "something was ended with no setup assistant over the desktop"; fi
setup 0 "guest setup done" ASSISTANT_OF="$(($(id -u) + 1))"
if grep pkill "$dir/calls" > /dev/null; then fail "another user's setup assistant was ended: $(cat "$dir/calls")"; fi
ok "a setup assistant of another user, as macOS's set-up user runs at the console, is left alone"
setup 0 "::warning::macos-vm: the setup assistant was over the desktop at the end" ASSISTANT_OF="$(id -u)"
grep -F "sudo pkill -u $(id -u) -x Setup Assistant" "$dir/calls" > /dev/null || fail "it was not ended: $(cat "$dir/calls")"
ok "the row's user's setup assistant over the desktop at the end of the setup is ended, with a warning"
setup 0 "guest setup done" ROW_LABEL=macos-26 ROW_VIRTUAL_MAC=mac-26
grep -F "check_label macos-26 mac-26" "$dir/calls" > /dev/null || fail "the system was not compared with the row's label: $(cat "$dir/calls")"
setup 1 "" ROW_LABEL=macos-26 LABEL_EXIT=1 ROW_SAFARI=true
if grep -F safaridriver "$dir/calls" > /dev/null; then fail "the setup went on after a system that is not the label's"; fi
ok "the guest is compared with the row's label before anything is set up, and a difference ends the setup"

# --- the pinned oras ---------------------------------------------------------
# The install is a stub: it says what ensure_oras.sh says, installed or not.
mkdir -p "$dir/actions/capabilities/registry-cache" "$dir/broken"
cat > "$dir/actions/capabilities/registry-cache/ensure_oras.sh" <<'STUB'
echo ensure_oras >> "$CALLS"
echo "available=${ORAS_AVAILABLE:-true}" >> "$RESULT_FILE"
STUB
printf '#!/bin/sh\nexit 1\n' > "$dir/broken/python3"
chmod +x "$dir/broken/python3"
oras_path='export PATH="/opt/oras:$PATH"'
setup 0 "guest setup done"
if grep ensure_oras "$dir/calls" > /dev/null; then fail "oras was installed for a row with no registry-cache"; fi
setup 0 "no cache is restored or saved in the machine, the row builds from nothing: cache registry-cache" ROW_REGISTRY_CACHE=selfcheck
grep ensure_oras "$dir/calls" > /dev/null || fail "the pinned oras was not installed: $(cat "$dir/calls")"
grep -F "$oras_path" "$dir/state/env.sh" > /dev/null || fail "env.sh lacks the oras folder: $(cat "$dir/state/env.sh")"
ok "a row with registry-cache gets the pinned oras on its path, and a line says its cache is left out"
setup 0 "guest setup done" ROW_REGISTRY_CACHE=pana ORAS_AVAILABLE=false
if grep -F "$oras_path" "$dir/state/env.sh" > /dev/null; then fail "the path names an oras that was not installed"; fi
ok "an oras that could not be installed leaves the row going, with no path to it"
setup 1 "this machine's python3 does not run" ROW_REGISTRY_CACHE=selfcheck PATH="$dir/broken:$dir/bin:$PATH"
if grep ensure_oras "$dir/calls" > /dev/null; then fail "the setup went on with no python3"; fi
ok "a python3 that does not run is red"
# --- a phone, on the host or in the guest -------------------------------------
# The JDK is a stub archive, sdkmanager a stub that makes adb, and the script that
# installs the emulator and its image writes what it was asked.
mkdir -p "$dir/actions/capabilities/android-emulator" "$dir/jdk-image/jdk/Contents/Home/bin"
printf '#!/bin/sh\nexit 0\n' > "$dir/jdk-image/jdk/Contents/Home/bin/java"
chmod +x "$dir/jdk-image/jdk/Contents/Home/bin/java"
tar -C "$dir/jdk-image" -czf "$dir/jdk.tar.gz" jdk
printf 'cp %q "$3"\n' "$dir/jdk.tar.gz" > "$dir/tool/fetch_verified.sh"
cat > "$dir/bin/sdkmanager" <<'STUB'
#!/bin/sh
case "$*" in platform-tools) mkdir -p "$ANDROID_HOME/platform-tools" && printf '#!/bin/sh\n' > "$ANDROID_HOME/platform-tools/adb" && chmod +x "$ANDROID_HOME/platform-tools/adb" ;; esac
STUB
chmod +x "$dir/bin/sdkmanager"
printf 'echo "emulator_version $INPUTS_API_LEVEL $INPUTS_IMAGE" >> "$CALLS"\n' > "$dir/actions/capabilities/android-emulator/emulator_version.sh"
setup 0 "guest setup done" ROW_ANDROID_EMULATOR=true ROW_API_LEVEL=30
grep -F 'export ANDROID_SERIAL=10.0.2.2:5555' "$dir/state/env.sh" > /dev/null || fail "a phone on the host is not named"
if grep -F emulator_version "$dir/calls" > /dev/null; then fail "the host's phone installed an emulator in the guest"; fi
rm -rf "$dir/home/android-sdk"
setup 0 "guest setup done" ROW_ANDROID_EMULATOR=true ROW_API_LEVEL=30 ROW_ANDROID_ACCEL=none
if grep -F ANDROID_SERIAL "$dir/state/env.sh" > /dev/null; then fail "a phone of the guest is named as one on the host"; fi
grep -F 'emulator_version 30' "$dir/calls" > /dev/null || fail "the emulator and image were not installed: $(cat "$dir/calls")"
ok "a phone on the host is named by its address; a phone of the guest gets its emulator and image"

echo "guest_macos_setup_test: all cases pass"
