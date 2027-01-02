#!/usr/bin/env bash
# Tests: screen_level.sh check_screen_key.sh screen_lib.sh prepare_screen.sh screen_arm64.sh guest_screen.sh
# Proves the arm64 machine's screen offline.
#   level    which keys of a row ask for which screen
#   host     prepare_screen.sh: the package, udmabuf and lavapipe's file
#   guest    guest_screen.sh in a folder that stands for the system, with stubs for every
#            program that would change one
#   boot     boot_macos_vm.sh with a screen: qemu is a stub that is a real process, and ssh
#            a stub that answers as the guest does at each step
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir="$(mktemp -d)"
clean_up() {
  kill -9 "$(cat "$dir/vm/pid" 2>/dev/null)" 2>/dev/null || true
  bash "$here/watch_memory.sh" --end "$dir/vm" 2>/dev/null || true
  rm -rf "$dir"
}
trap clean_up EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" > /dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

scripts="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$scripts" "$dir/ci/tool/ci" "$dir/bin" "$dir/guest-bin" "$dir/arm" "$dir/old" "$dir/system" "$dir/icd"
cp "$here"/*.sh "$here"/*.py "$scripts/"
mkdir -p "$dir/ci/actions/capabilities/android-emulator"
cp "$root/actions/capabilities/android-emulator/phone_user.sh" "$dir/ci/actions/capabilities/android-emulator/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$root/tool/ci/guard_lib.sh" "$root/tool/ci/close_host.sh" "$root/tool/ci/refused_ports.sh" "$root/tool/ci/grant_access.sh" "$dir/ci/tool/ci/"
printf '#!/usr/bin/env bash\necho "apt $*" >> "$CALLS"\n' > "$dir/ci/tool/ci/apt_install.sh"
echo '{}' > "$dir/icd/lvp_icd.x86_64.json"

# --- level -----------------------------------------------------------------

# level <expected level> [VAR=value...]
level() {
  local want="$1"
  shift
  rm -f "$dir/result"
  env -u INPUTS_SCREEN -u ROW_CHROME -u ROW_SAFARI -u ROW_IOS_SIMULATOR INPUTS_ARCH=arm64 RESULT_FILE="$dir/result" \
    "$@" bash "$scripts/screen_level.sh" > "$dir/out" 2>&1 || { cat "$dir/out" >&2; fail "screen_level.sh failed for: $*"; }
  has "$dir/result" "level=$want"
}
level none
level none ROW_CHROME=false ROW_SAFARI=false ROW_IOS_SIMULATOR=false ROW_FIREFOX=true
ok "a row that draws nothing, a headless Firefox too, gets no screen"
level device ROW_CHROME=true
level device ROW_CHROME=92
ok "a row with Chrome, the pinned build or a floor, gets the device alone"
level login ROW_SAFARI=true
level login ROW_IOS_SIMULATOR=true ROW_CHROME=true
ok "a row with Safari or an iOS simulator gets the device and a login"
level login INPUTS_SCREEN=login
level none INPUTS_SCREEN=none ROW_SAFARI=true
ok "a level that is named wins over the keys"
level none INPUTS_ARCH=x64 ROW_SAFARI=true INPUTS_SCREEN=login
ok "the x64 machine, which has its display in its image, gets none"
if env INPUTS_ARCH=arm64 INPUTS_SCREEN=window bash "$scripts/screen_level.sh" > "$dir/out" 2>&1; then fail "an unknown level passed"; fi
has "$dir/out" "none, device or login, got 'window'"
ok "an unknown level is refused by name"

# key <expected exit> <text of the output> [VAR=value...]
key() {
  local want="$1" text="$2" got=0
  shift 2
  env -u ROW_MACOS_VM -u ROW_SCREEN "$@" bash "$scripts/check_screen_key.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "check_screen_key.sh: exit $got, expected $want, for: $*"; }
  if [ -n "$text" ]; then has "$dir/out" "$text"; fi
}
key 0 "" RUNNER_OS=Linux
[ ! -s "$dir/out" ] || fail "a row without the key got a line about it"
key 0 "asks for the screen 'login'" RUNNER_OS=Linux ROW_MACOS_VM=arm64 ROW_SCREEN=login
key 0 "changes nothing on this Mac" RUNNER_OS=macOS ROW_SCREEN=device
ok "the key is taken in the machine, and changes nothing on a Mac, which has its screen"
key 1 "carries screen: login and runs on Linux with no macos-vm" RUNNER_OS=Linux ROW_SCREEN=login
key 1 "carries screen: device and runs on Windows" RUNNER_OS=Windows ROW_SCREEN=device
key 1 "is device or login, got 'window'" RUNNER_OS=macOS ROW_SCREEN=window
key 1 "is device or login, got 'none'" RUNNER_OS=Linux ROW_MACOS_VM=arm64 ROW_SCREEN=none
ok "a row of another runner that carries the key, and an unknown value, are refused by the key's name"

# --- host ------------------------------------------------------------------

cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $*" >> "$CALLS"
case "$1" in -E | --preserve-env=*) shift ;; esac
if [ "$1" = tee ]; then cat > /dev/null; fi
if [ "$1" = modprobe ] && [ -n "${MODULE_MAKES:-}" ]; then : > "$MODULE_MAKES"; fi
# The machine's way to the host is closed (tool/ci/close_host.sh), and qemu starts under setpriv.
case "$1" in setpriv | groupadd | iptables | useradd | usermod | setfacl) exec "$@" ;; esac
STUB
printf '#!/usr/bin/env bash\nwhile [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n' > "$dir/bin/setpriv"
printf '#!/usr/bin/env bash\necho "ci-guest:x:997:"\n' > "$dir/bin/getent"
# The machine's user is made and granted by these (close_host.sh, grant_access.sh).
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/useradd"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/usermod"
printf '#!/usr/bin/env bash\n[ -z "${CALLS:-}" ] || echo "setfacl $*" >> "$CALLS"\n' > "$dir/bin/setfacl"
chmod +x "$dir/bin/useradd" "$dir/bin/usermod" "$dir/bin/setfacl"
printf '#!/usr/bin/env bash\n[ "$1" != -C ] || exit 1\n' > "$dir/bin/iptables"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/groupadd"
chmod +x "$dir/bin/sudo" "$dir/bin/setpriv" "$dir/bin/getent" "$dir/bin/iptables" "$dir/bin/groupadd"
# host <expected exit> [VAR=value...]
host() {
  local want="$1" got=0
  shift
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" MACOS_VM_UDMABUF="$dir/udmabuf" MACOS_VM_ICD_DIR="$dir/icd" MACOS_VM_SCREEN=device \
    "$@" bash "$scripts/prepare_screen.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "prepare_screen.sh: exit $got, expected $want, for: $*"; }
}
: > "$dir/udmabuf"
host 0 MACOS_VM_SCREEN=none
[ ! -s "$dir/calls" ] || fail "a host was changed for a row with no screen"
ok "a row with no screen changes nothing on the host"
host 0
has "$dir/calls" "apt mesa-vulkan-drivers"
has "$dir/calls" "sudo tee /sys/kernel/mm/transparent_hugepage/shmem_enabled"
hasnt "$dir/calls" "modprobe"
has "$dir/out" "$dir/icd/lvp_icd.x86_64.json"
ok "a host gets lavapipe and large pages for shared memory, and names the file that draws"
rm "$dir/udmabuf"
host 0 MODULE_MAKES="$dir/udmabuf"
has "$dir/calls" "sudo modprobe udmabuf"
rm "$dir/udmabuf"
host 1
has "$dir/out" "has no $dir/udmabuf"
ok "udmabuf is loaded when it is a module, and a host without it is refused"
: > "$dir/udmabuf"
host 1 MACOS_VM_ICD_DIR="$dir/no-such-folder"
has "$dir/out" "lavapipe is not installed"
ok "a host where the package brought no lavapipe is refused"

# --- guest -----------------------------------------------------------------

system="$dir/mac"
# The programs that change a system only write their words down; sudo runs the few that
# write into the folder standing for the system.
for stub in defaults sync; do printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\n' "$stub" > "$dir/guest-bin/$stub"; done
cat > "$dir/guest-bin/launchctl" <<'STUB'
#!/bin/sh
echo "launchctl $*" >> "$CALLS"
case "$*" in *"${LAUNCHCTL_REFUSES:-no such word}"*) echo "Could not find domain for: $2" >&2; exit 113 ;; esac
STUB
cat > "$dir/guest-bin/defaults" <<'STUB'
#!/bin/sh
echo "defaults $*" >> "$CALLS"
case "$*" in *"${DEFAULTS_REFUSES:-no such word}"*) exit 1 ;; esac
STUB
cat > "$dir/guest-bin/plutil" <<'STUB'
#!/bin/sh
echo "plutil $*" >> "$CALLS"
if [ "$1" = -extract ]; then basename "$4" .plist; fi
STUB
cat > "$dir/guest-bin/sudo" <<'STUB'
#!/bin/sh
echo "sudo $*" >> "$CALLS"
case "$1" in
  tee | chmod | mkdir | touch | rm) exec "$@" ;;
  chown) exit 0 ;;
  *) exec "$@" ;;
esac
STUB
chmod +x "$dir"/guest-bin/*
# guest <expected exit> [VAR=value...] -- <arguments>
guest() {
  local want="$1" got=0 vars=()
  shift
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  rm -rf "$system"
  mkdir -p "$system/etc/sudoers.d" "$system/var/db" "$system/Library/Preferences" "$system/System/Library/LaunchAgents" "$system/Users/runner"
  for agent in com.apple.wallpaper.agent com.apple.chronod com.apple.notificationcenterui com.apple.Finder; do
    : > "$system/System/Library/LaunchAgents/$agent.plist"
  done
  echo old > "$system/etc/kcpassword"
  : > "$dir/calls"
  env PATH="$dir/guest-bin:$PATH" CALLS="$dir/calls" SETUP_ROOT="$system" ${vars[@]+"${vars[@]}"} \
    bash "$scripts/guest_screen.sh" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "guest_screen.sh $*: exit $got, expected $want"; }
}
guest 0 -- device
[ ! -e "$system/etc/kcpassword" ] || fail "the image's automatic login is still there"
has "$dir/calls" "defaults delete $system/Library/Preferences/com.apple.loginwindow autoLoginUser"
[ ! -e "$system/usr/local/bin/in-session" ] || fail "the device alone got a session"
ok "for the device alone nobody is logged in by the system"
guest 0 -- login 0ffc3c4db7ceddeaa3b91f7d
[ "$(xxd -p "$system/etc/kcpassword")" = 0ffc3c4db7ceddeaa3b91f7d ] || fail "/etc/kcpassword holds other bytes"
has "$dir/calls" "defaults write $system/Library/Preferences/com.apple.loginwindow autoLoginUser -string runner"
[ -x "$system/usr/local/bin/in-session" ] || fail "nothing puts a command into the session"
has "$system/usr/local/bin/in-session" 'launchctl asuser "$(id -u)"'
has "$system/usr/local/bin/in-session" 'DARWIN_USER_TEMP_DIR'
has "$system/etc/sudoers.d/in-session" '!use_pty'
[ -e "$system/var/db/.AppleSetupDone" ] || fail "the assistant would open at the first login"
[ -f "$system/Users/runner/.skipbuddy" ] || fail "no .skipbuddy in runner's home, so the assistant would open at the first login"
hasnt "$dir/calls" "com.apple.SetupAssistant"
has "$dir/calls" "defaults -currentHost write com.apple.screensaver idleTime -int 0"
ok "for a login runner is logged in by the system, with no setup assistant to start and no lock, and a command can be put into its session"
has "$dir/calls" "defaults write com.apple.universalaccess reduceTransparency -bool true"
for agent in com.apple.wallpaper.agent com.apple.chronod com.apple.notificationcenterui; do has "$dir/calls" "launchctl disable user/$(id -u)/$agent"; done
hasnt "$dir/calls" "launchctl disable gui/"
hasnt "$dir/calls" "com.apple.Finder"
ok "the desktop is calm: no effects, and the agents of the wallpaper, the widgets and the notification centre are off"
guest 3 DEFAULTS_REFUSES=reduceMotion -- login 0ffc3c4db7ceddeaa3b91f7d
has "$dir/out" "could not set: no motion"
has "$dir/calls" "launchctl disable"
ok "a setting of the calm desktop that is refused is named, and the rest is still set"
guest 3 LAUNCHCTL_REFUSES=user/"$(id -u)"/com.apple.chronod -- login 0ffc3c4db7ceddeaa3b91f7d
has "$dir/out" "could not set: no wallpaper, widgets or notification centre"
has "$dir/out" "the agent com.apple.chronod was refused in user/$(id -u), exit 113: Could not find domain for: user/$(id -u)/com.apple.chronod"
hasnt "$dir/out" "com.apple.wallpaper.agent was refused"
has "$dir/calls" "launchctl disable user/$(id -u)/com.apple.notificationcenterui"
ok "a refused agent is named with the command's own words, and the other agents are still switched off"
guest 1 DEFAULTS_REFUSES=autoLoginUser -- login 0ffc3c4db7ceddeaa3b91f7d
guest 1 -- login
guest 2 -- window
ok "a login that cannot be set, a missing password and an unknown level are red"

# --- boot ------------------------------------------------------------------

cat > "$dir/arm/qemu-system-aarch64" <<'STUB'
#!/usr/bin/env bash
# This stub stands for a QEMU that reads REIMS_VGPU_LINUX_FLOOR.
case "$*" in *check=on*) echo "Rootstock can run here"; exit 0 ;; esac
echo "qemu $*" >> "$CALLS"
lives="${QEMU_LIVES:-60}"
case "$*" in
  *reims-graphics-pci*)
    echo "qemu's screen: floor=${REIMS_VGPU_LINUX_FLOOR:-} window=${REIMS_VGPU_WINDOW:-} driver=${VK_DRIVER_FILES:-}" >> "$CALLS"
    : > "$FLAGS/graphics"
    lives="${QEMU_SCREEN_LIVES:-60}" ;;
esac
echo "a line of qemu"
exec sleep "$lives"
STUB
grep -v REIMS_VGPU_LINUX_FLOOR "$dir/arm/qemu-system-aarch64" > "$dir/old/qemu-system-aarch64"
for image in arm old; do
  echo arm64 > "$dir/$image/arch"
  echo libslirp0 > "$dir/$image/packages.txt"
  for name in rootstock.bin ambrosia.bin Config.cpio; do echo "$name" > "$dir/$image/$name"; done
done
# The memory of a hosted runner, 15,982 MiB, and a group tree of the test's own, so that a
# rule on the host's memory reads the same on every machine.
echo "MemTotal:       16365568 kB" > "$dir/meminfo"
mkdir -p "$dir/cgroup"
echo "the arm64 disk" > "$dir/system/disk.img"
echo "sha256:x" > "$dir/system/digest"
python3 - "$dir/system" <<'PYTHON'
import base64, json, plistlib, sys
with open(sys.argv[1] + "/nvram.bin", "wb") as nvram:
    nvram.write(b"h" * 16384 + b"the rest")
ecid = base64.b64encode(plistlib.dumps({"ECID": 4711})).decode()
with open(sys.argv[1] + "/config.json", "w") as config:
    json.dump({"ecid": ecid}, config)
PYTHON
printf '#!/usr/bin/env bash\ncat > /dev/null\n' > "$dir/bin/socat"
printf '#!/usr/bin/env bash\nexit 1\n' > "$dir/bin/convert"
# The machine runs on Linux, whose cp takes words that a Mac's does not.
cat > "$dir/bin/cp" <<'STUB'
#!/usr/bin/env bash
words=()
for word; do case "$word" in --*) ;; *) words+=("$word") ;; esac; done
exec /bin/cp "${words[@]}"
STUB
printf '#!/usr/bin/env bash\nshift\nBY_PASSWORD=1 exec "$@"\n' > "$dir/bin/sshpass"
printf '#!/usr/bin/env bash\necho "[127.0.0.1]:2222 ssh-ed25519 AAAAARM"\n' > "$dir/bin/ssh-keyscan"
# The guest: what it answers depends on whether the machine has its graphics device yet.
cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
for last; do :; done
echo "ssh ${BY_PASSWORD:+password }$([ -f "$FLAGS/graphics" ] && echo "with a screen" || echo "first boot"): $last" >> "$CALLS"
if [ -n "${BY_PASSWORD:-}" ] && [ -f "$FLAGS/key" ]; then exit 255; fi
if [ -f "$FLAGS/graphics" ] && [ -n "${SCREEN_IS_DEAF:-}" ]; then exit 255; fi
case "$last" in
  *authorized_keys*) cat > "$FLAGS/key" ;;
  "cat > /tmp/user.sh"* | "bash -s") cat > /dev/null ;;
  "cat > /tmp/screen.sh"*) cat > "$FLAGS/sent.sh"; exit "${GUEST_EXIT:-0}" ;;
  "sudo shutdown -h now") [ -n "${NO_SHUTDOWN:-}" ] || kill "$(cat "$VM/pid")" ;;
  # AGENT_SAYS: what launchd says of the guest agent; `nothing` is a guest that lists no such line.
  "sudo launchctl print-disabled system") [ "${AGENT_SAYS:-}" = nothing ] || printf '\t"org.cirruslabs.tart-guest-daemon" => %s\n' "${AGENT_SAYS:-disabled}" ;;
  SSH_ORIGINAL_COMMAND=*) echo "${SESSION_SAYS:-Aqua runner}" ;;
  'echo "$(launchctl managername)'*) echo "${FORCED_SAYS:-Aqua runner}" ;;
  "stat -f %Su /dev/console") echo "${OWNER:-root}" ;;
  system_profiler*) printf '%s\n' "${DISPLAYS-      Chipset Model: llvmpipe
      Metal Support: Metal 3
          Resolution: 1024 x 768}" ;;
  *ForceCommand*) cat > /dev/null; : > "$FLAGS/session"; exit "${FORCE_EXIT:-0}" ;;
  # ASSISTANT: `once` is a setup assistant that stays ended, `back` one that does not,
  # `late` one whose window opens 2 seconds after sshd was told to use the session,
  # `other` one of another user, which a look that names no user finds too.
  pgrep*"Setup Assistant"*)
    [ -z "${LOOK_EXIT:-}" ] || exit "$LOOK_EXIT"
    if [ "${ASSISTANT:-}" = other ]; then
      case "$last" in *'-u "$(id -u)"'*) exit 1 ;; esac
      exit 0
    fi
    if [ "${ASSISTANT:-}" = late ]; then
      [ ! -f "$FLAGS/ended" ] && python3 -c 'import os, sys, time; sys.exit(time.time() - os.path.getmtime(sys.argv[1]) < 2)' "$FLAGS/session" || exit 1
      exit 0
    fi
    [ "${ASSISTANT:-}" = back ] || { [ "${ASSISTANT:-}" = once ] && [ ! -f "$FLAGS/ended" ]; } || exit 1 ;;
  "sudo pkill "*"Setup Assistant"*) : > "$FLAGS/ended" ;;
esac
STUB
chmod +x "$dir"/bin/* "$dir"/arm/qemu-system-aarch64 "$dir"/old/qemu-system-aarch64

# boot <expected exit> [VAR=value...]: one boot in a fresh state folder.
boot() {
  local want="$1" got=0
  shift
  kill -9 "$(cat "$dir/vm/pid" 2>/dev/null)" 2>/dev/null || true
  bash "$scripts/watch_memory.sh" --end "$dir/vm"
  rm -rf "$dir/vm" "$dir/flags"
  mkdir -p "$dir/flags"
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" FLAGS="$dir/flags" VM="$dir/vm" RUNNER_TEMP="$dir" INPUTS_ARCH=arm64 \
    MACOS_VM_DIR="$dir/vm" MACOS_VM_IMAGE_DIR="$dir/arm" MACOS_VM_SYSTEM_DIR="$dir/system" MACOS_VM_ICD_DIR="$dir/icd" \
    MACOS_VM_MEMINFO="$dir/meminfo" MACOS_VM_CGROUP="$dir/cgroup" \
    MACOS_VM_START_PAUSE=0.3 MACOS_VM_LOGIN_PAUSE=0.2 MACOS_VM_SCREEN_PAUSE=0.2 MACOS_VM_ASSISTANT_PAUSE=0.1 MACOS_VM_TRY_LIMIT=5 MACOS_VM_END_LIMIT=20 \
    "$@" bash "$scripts/boot_macos_vm.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want, for: $*"; }
}
alive() { [ -f "$dir/vm/pid" ] && kill -0 "$(cat "$dir/vm/pid")" 2>/dev/null; }
# The line of the sudo that starts qemu names its words again, so it is not counted.
count() { grep -v '^sudo --preserve-env=' "$dir/calls" | grep -c -F -- "$1" || true; }

boot 0
has "$dir/calls" "-m 8192M"
hasnt "$dir/calls" "reims-graphics-pci"
hasnt "$dir/calls" "Config.cpio"
[ "$(count "qemu -accel")" = 1 ] || fail "a machine with no screen was started more than once"
ok "a row with no screen gets the machine as before: one start, 8 GB, no device"

boot 0 MACOS_VM_SCREEN=login
alive || fail "no machine runs after a boot with a login"
[ "$(count "qemu -accel")" = 2 ] || fail "the machine was not started a second time"
[ "$(count "-m 6144M")" = 2 ] || fail "a machine with a screen did not get 6144 MB both times"
[ "$(count "reims-graphics-pci,resolution=1024x768")" = 1 ] || fail "the device is not on the second start alone"
[ "$(count "Config.cpio")" = 1 ] || fail "the kernel additions are not on the second start alone"
has "$dir/calls" "qemu's screen: floor=cpu window=0 driver=$dir/icd/lvp_icd.x86_64.json"
ok "with a screen the machine starts again with the device, on lavapipe alone, with 6 GB"

# The guest agent shuts the Mac down without its port, and macOS 27 spins on the port.
[ "$(count "virtconsole,bus=tart.0")" = 1 ] || fail "the agent's port is not on the first start alone: $(cat "$dir/calls")"
hasnt "$dir/out" "the second start keeps the agent's port"
ok "where the guest says the agent is off, the second start has no port for it"
for said in enabled false nothing; do
  boot 0 MACOS_VM_SCREEN=login AGENT_SAYS="$said"
  [ "$(count "virtconsole,bus=tart.0")" = 2 ] || fail "with '$said' the port left the second start: $(cat "$dir/calls")"
  has "$dir/out" "the second start keeps the agent's port"
done
ok "where the guest does not say so, the second start keeps the port, which a warning says"
boot 0 MACOS_VM_SCREEN=login AGENT_SAYS=true
[ "$(count "virtconsole,bus=tart.0")" = 1 ] || fail "an older launchd's 'true' was not read as off: $(cat "$dir/calls")"
ok "the word an older launchd gives for off is read as off"
boot 0 MACOS_VM_SCREEN=login
cmp "$dir/flags/sent.sh" "$scripts/guest_screen.sh" || fail "another script was sent to the guest"
has "$dir/calls" "ssh first boot: cat > /tmp/screen.sh && bash /tmp/screen.sh login 0ffc3c4db7ceddeaa3b91f7d < /dev/null"
has "$dir/calls" "ssh first boot: sudo shutdown -h now"
has "$dir/calls" "ssh with a screen: SSH_ORIGINAL_COMMAND="
has "$dir/calls" "ForceCommand /usr/local/bin/in-session"
has "$dir/out" "every command runs in the session at the screen"
has "$dir/out" "macos-vm: screen: Metal Support: Metal 3"
has "$dir/out" "the screen is ready (login)"
[ "$(count "ssh with a screen: bash -s")" = 0 ] || fail "what runs with nobody logged in was halted under a login"
ok "a login: runner's password goes in as the login window reads it, the session is waited for, and sshd puts every command into it"

[ "$(count 'pgrep -u "$(id -u)" -x "Setup Assistant"')" = 1 ] || fail "the screen was not looked at for the setup assistant"
hasnt "$dir/calls" "pkill"
hasnt "$dir/out" "setup assistant"
ok "with no setup assistant over the desktop nothing is ended and nothing said"
boot 0 MACOS_VM_SCREEN=login ASSISTANT=other
hasnt "$dir/calls" "pkill"
hasnt "$dir/out" "setup assistant"
ok "a setup assistant of another user, as macOS's set-up user runs at the console, is left alone"
boot 0 MACOS_VM_SCREEN=login ASSISTANT=once MACOS_VM_ASSISTANT_PAUSE=0.1
has "$dir/calls" 'sudo pkill -u "$(id -u)" -x "Setup Assistant"'
has "$dir/out" "the setup assistant was open over the desktop, and was ended"
hasnt "$dir/out" "::warning::"
[ "$(count 'pgrep -u "$(id -u)" -x "Setup Assistant"')" = 2 ] || fail "the screen was not looked at again"
ok "a setup assistant over the desktop is ended, which a line says"
boot 0 MACOS_VM_SCREEN=login ASSISTANT=back MACOS_VM_ASSISTANT_PAUSE=0.1
has "$dir/out" "::warning::macos-vm: the setup assistant is open again"
has "$dir/out" "the screen is ready (login)"
ok "one that comes back is a warning by name, and not red"
boot 0 MACOS_VM_SCREEN=login ASSISTANT=late MACOS_VM_ASSISTANT_PAUSE=3
has "$dir/out" "the setup assistant was open over the desktop, and was ended"
ok "a window that opens only some seconds after the session answers is still seen"
boot 0 MACOS_VM_SCREEN=login LOOK_EXIT=255
has "$dir/out" "::warning::macos-vm: could not look for the setup assistant over the desktop (exit 255)"
ok "a look that fails is a warning, never a silent pass"

boot 0 MACOS_VM_SCREEN=device MACOS_VM_SCREEN_SIZE=800x600 INPUTS_MEMORY_MB=7000
has "$dir/calls" "reims-graphics-pci,resolution=800x600"
has "$dir/calls" "-m 7000M"
has "$dir/calls" "ssh first boot: cat > /tmp/screen.sh && bash /tmp/screen.sh device  < /dev/null"
[ "$(count "ssh with a screen: bash -s")" = 1 ] || fail "what runs with nobody logged in was not halted again"
hasnt "$dir/calls" "ForceCommand"
hasnt "$dir/calls" "SSH_ORIGINAL_COMMAND"
has "$dir/out" "the screen is ready (device)"
ok "the device alone: no session is waited for, the quiet step runs again, and a named size and memory are kept"

boot 1 MACOS_VM_SCREEN=login SESSION_SAYS="Background runner" OWNER=runner MACOS_VM_SCREEN_LIMIT=1
has "$dir/out" "runner's session at the screen took no command in 1 seconds; the screen's owner is runner"
has "$dir/out" "the machine did not get its screen"
hasnt "$dir/calls" "ForceCommand"
if alive; then fail "a machine without its screen still runs"; fi
ok "a screen that names runner its owner while commands still run outside the session is waited for, and red at the limit"
boot 1 MACOS_VM_SCREEN=login FORCED_SAYS="Background runner"
has "$dir/out" "would run in 'Background runner'"
boot 1 MACOS_VM_SCREEN=login FORCE_EXIT=1
has "$dir/out" "sshd refuses the setting"
ok "a row whose commands would not land in the session is red"
boot 1 MACOS_VM_SCREEN=device DISPLAYS="      Displays:"
has "$dir/out" "macOS lists no display with Metal"
ok "a machine that lists no Metal display is red before the row"
boot 1 MACOS_VM_SCREEN=device SCREEN_IS_DEAF=1 MACOS_VM_LOGIN_LIMIT=1
has "$dir/out" "ssh did not answer within 1 seconds of the start with the graphics device"
boot 1 MACOS_VM_SCREEN=device SCREEN_IS_DEAF=1 QEMU_SCREEN_LIVES=1
has "$dir/out" "the machine with the graphics device ended; it said: a line of qemu"
ok "a second start that never answers, or ends, is red with its reason"
boot 0 MACOS_VM_SCREEN=login GUEST_EXIT=3
has "$dir/out" "::warning::macos-vm: not every setting of a calm desktop"
boot 1 MACOS_VM_SCREEN=login GUEST_EXIT=1
has "$dir/out" "could not be set up for its screen (exit 1)"
[ "$(count "qemu -accel")" = 1 ] || fail "the machine was started again after a setup that failed"
ok "a calm desktop that is refused is a warning, and a setup that fails is red before the second start"
boot 0 MACOS_VM_SCREEN=device NO_SHUTDOWN=1 MACOS_VM_END_LIMIT=1
has "$dir/out" "did not switch itself off in 1 seconds, so it is ended"
has "$dir/out" "the screen is ready (device)"
ok "a guest that does not shut down in time is ended, and the machine starts again"
boot 1 MACOS_VM_SCREEN=device MACOS_VM_IMAGE_DIR="$dir/old"
has "$dir/out" "does not read REIMS_VGPU_LINUX_FLOOR, so it is older than the screen"
boot 1 MACOS_VM_SCREEN=device MACOS_VM_ICD_DIR="$dir/no-such-folder"
has "$dir/out" "lavapipe is not installed"
ok "an emulator from before our patch, and a host without lavapipe, are red by name"

boot 1 MACOS_VM_SCREEN=login INPUTS_ARCH=x64
has "$dir/out" "a screen (login) is given to the arm64 machine only"
boot 1 MACOS_VM_SCREEN=device MACOS_VM_ANDROID=true
has "$dir/out" "a screen (device) and an Android phone"
boot 1 MACOS_VM_SCREEN=window
has "$dir/out" "none, device or login, got 'window'"
[ ! -s "$dir/calls" ] || fail "something started for a screen that is refused"
ok "a screen for the x64 machine, one beside an Android phone and an unknown one are refused before anything starts"
echo "screen_test: all cases pass"
