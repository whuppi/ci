#!/usr/bin/env bash
# Tests: boot_macos_vm.sh boot_arm64.sh add_user_arm64.sh stop_macos_vm.sh watch_memory.sh macos_vm_lib.sh macos_vm_limits.sh
# Proves the start and the end of the virtual machine offline, for both processors. The
# scripts run in a copy of their tree whose package script is a stub; qemu is a stub that
# is a real process, and ssh is a stub that remembers whether the run's key was put in.
#   x64    a normal boot, a machine that ends early, one that never answers, one that
#          keeps its password login, an image of another arch
#   arm64  a normal boot, one that gives no host key, tools that hang
#   end    stop_macos_vm.sh, and a guest that does not shut down in time
#   memory the host's numbers during a row, and the swap a machine may use
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir="$(mktemp -d)"
clean_up() {
  kill -9 "$(cat "$dir/vm/pid" 2>/dev/null)" 2>/dev/null || true
  chmod -R u+w "$dir"
  bash "$scripts/watch_memory.sh" --end "$dir/vm" 2>/dev/null || true
  rm -rf "$dir"
}
trap clean_up EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" > /dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

# --- the tree and the stubs ------------------------------------------------

scripts="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$scripts" "$dir/ci/tool/ci" "$dir/bin" "$dir/image" "$dir/arm" "$dir/system"
cp "$here"/*.sh "$here"/*.py "$scripts/"
mkdir -p "$dir/ci/actions/capabilities/android-emulator"
cp "$root/actions/capabilities/android-emulator/phone_user.sh" "$dir/ci/actions/capabilities/android-emulator/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$root/tool/ci/guard_lib.sh" "$root/tool/ci/close_host.sh" "$root/tool/ci/refused_ports.sh" "$root/tool/ci/grant_access.sh" "$dir/ci/tool/ci/"
printf '#!/usr/bin/env bash\necho "apt $*" >> "$CALLS"\n' > "$dir/ci/tool/ci/apt_install.sh"

cat > "$dir/bin/qemu-system-x86_64" <<'STUB'
#!/usr/bin/env bash
# The question for its options ends at once, as qemu's does: it is no machine.
case "$*" in -help) echo "${QEMU_HELP:-a list of options}"; exit 0 ;; esac
echo "qemu $*" >> "$CALLS"
echo "key in qemu: ${MACOS_VM_IMAGE_KEY:-none}" >> "$CALLS"
[ -z "${QEMU_DIES:-}" ] || kill -s "$QEMU_DIES" "$$"
[ -z "${QEMU_REFUSES:-}" ] || { echo "$QEMU_REFUSES" >&2; exit "${QEMU_EXIT:-1}"; }
echo "${QEMU_SAYS:-a line of qemu}"
exec sleep "${QEMU_LIVES:-60}"
STUB
{
  head -n 1 "$dir/bin/qemu-system-x86_64"
  echo 'case "$*" in *check=on*) echo "${CHECK_SAYS:-Rootstock can run here}"; exit "${CHECK_EXIT:-0}" ;; esac'
  tail -n +2 "$dir/bin/qemu-system-x86_64"
} > "$dir/arm/qemu-system-aarch64"
cat > "$dir/bin/qemu-img" <<'STUB'
#!/usr/bin/env bash
echo "qemu-img $*" >> "$CALLS"
for last; do :; done
echo overlay > "$last"
STUB
cat > "$dir/bin/socat" <<'STUB'
#!/usr/bin/env bash
read -r command file
[ "$command" != screendump ] || echo picture > "$file"
STUB
printf '#!/usr/bin/env bash\ncp "$1" "${@: -1}"\n' > "$dir/bin/convert"
# The machine runs on Linux, whose cp takes words that a Mac's does not.
cat > "$dir/bin/cp" <<'STUB'
#!/usr/bin/env bash
words=()
for word; do case "$word" in --*) ;; *) words+=("$word") ;; esac; done
exec /bin/cp "${words[@]}"
STUB
printf '#!/usr/bin/env bash\nshift\nBY_PASSWORD=1 exec "$@"\n' > "$dir/bin/sshpass"
cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
for last; do :; done
user=""
for word; do case "$word" in *@127.0.0.1) user="${word%@*}" ;; esac; done
echo "ssh ${BY_PASSWORD:+password }$user: $last" >> "$CALLS"
echo "$*" > "$SSH_WORDS"
[ -z "${SSH_HANGS:-}" ] || sleep 30
[ -z "${SSH_DOWN:-}" ] || exit 255
if [ -n "${BY_PASSWORD:-}" ] && [ -f "$KEY_IS_IN" ] && [ -z "${PASSWORD_STAYS:-}" ]; then exit 255; fi
case "$last" in
  *authorized_keys*) cat > "$KEY_IS_IN" ;;
  "sudo -n true"*) exit "${HOME_EXIT:-0}" ;;
  "bash -s")
    if grep mdutil > /dev/null; then echo "quiet as $user" >> "$CALLS"; exit "${QUIET_EXIT:-0}"; fi
    sleep "${TOOLS_SLEEP:-0}" ;;
  "sw_vers -productVersion"*) printf '%s\n' "${GUEST_MACOS:-27.2}"; [ -z "${NO_XCODE:-}" ] && printf 'Xcode %s\nBuild version 1A1\n' "${GUEST_XCODE:-27.2}"; exit 0 ;;
  sw_vers*) echo "a stub of macOS" ;;
  # RESTART_AFTER=<n>: after n asks the guest answers from another start.
  "sysctl -n kern.bootsessionuuid")
    if [ -n "${RESTART_AFTER:-}" ] && [ "$(grep -c -F 'kern.bootsessionuuid' "$CALLS")" -gt "$RESTART_AFTER" ]; then
      echo the-second-start
    else
      echo the-first-start
    fi ;;
  # LOSE_USER=<n>: the guest closes the connection on the first n tries to make the user.
  "cat > /tmp/user.sh"*)
    cat > /dev/null
    if [ "$(grep -c -F 'cat > /tmp/user.sh' "$CALLS")" -le "${LOSE_USER:-0}" ]; then
      echo "Connection to 127.0.0.1 closed by remote host." >&2
      exit 255
    fi
    exit "${USER_EXIT:-0}" ;;
esac
STUB
printf '#!/usr/bin/env bash\n[ -n "${NO_HOST_KEY:-}" ] || echo "[127.0.0.1]:2222 ssh-ed25519 AAAAARM"\n' > "$dir/bin/ssh-keyscan"
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $*" >> "$CALLS"
case "$1" in -E | --preserve-env=*) shift ;; esac
case "$1" in mkdir | tee) [ -z "${NO_GROUP:-}" ] || exit 1 ;; esac
exec "$@"
STUB
# The machine's way to the host is closed under a group (tool/ci/close_host.sh):
# setpriv runs what stands after --, and the firewall calls are written down.
printf '#!/usr/bin/env bash\necho "setpriv $*" >> "$CALLS"\nwhile [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n' > "$dir/bin/setpriv"
printf '#!/usr/bin/env bash\necho "ci-guest:x:997:"\n' > "$dir/bin/getent"
# The machine's user is made and granted by these (close_host.sh, grant_access.sh).
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/useradd"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/usermod"
printf '#!/usr/bin/env bash\n[ -z "${CALLS:-}" ] || echo "setfacl $*" >> "$CALLS"\n' > "$dir/bin/setfacl"
chmod +x "$dir/bin/useradd" "$dir/bin/usermod" "$dir/bin/setfacl"
printf '#!/usr/bin/env bash\necho "iptables $*" >> "$CALLS"\n[ "$1" != -C ] || exit 1\n' > "$dir/bin/iptables"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/groupadd"
chmod +x "$dir"/bin/* "$dir/arm/qemu-system-aarch64"
# meminfo <MiB in all> <MiB free> <MiB of 3000 swap used>
meminfo() {
  printf 'MemTotal: %d kB\nMemAvailable: %d kB\nSwapTotal: %d kB\nSwapFree: %d kB\n' \
    $(($1 * 1024)) $(($2 * 1024)) $((3000 * 1024)) $(((3000 - $3) * 1024)) > "$dir/meminfo.part"
  mv "$dir/meminfo.part" "$dir/meminfo"
}
meminfo 15982 14000 0

echo x64 > "$dir/image/arch"
echo "ssh-ed25519 AAAAX64 a comment" > "$dir/image/ssh_host.pub"
for name in OVMF_CODE.fd OVMF_VARS.fd OpenCore.qcow2 disk.qcow2; do echo "$name" > "$dir/image/$name"; done
echo arm64 > "$dir/arm/arch"
echo libslirp0 > "$dir/arm/packages.txt"
for name in rootstock.bin ambrosia.bin Config.cpio; do echo "$name" > "$dir/arm/$name"; done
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
chmod -R a-w "$dir/image"
before="$(cat "$dir"/image/* "$dir"/system/disk.img | cksum)"

# run <expected exit> [VAR=value...]: one boot in a fresh state folder.
run() {
  local want="$1" got=0
  shift
  kill -9 "$(cat "$dir/vm/pid" 2>/dev/null)" 2>/dev/null || true
  bash "$scripts/watch_memory.sh" --end "$dir/vm"
  rm -rf "$dir/vm" "$dir/key-is-in" "$dir/result"
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" SSH_WORDS="$dir/ssh-words" KEY_IS_IN="$dir/key-is-in" RUNNER_TEMP="$dir" \
    MACOS_VM_DIR="$dir/vm" MACOS_VM_IMAGE_DIR="$dir/image" MACOS_VM_SYSTEM_DIR="$dir/system" RESULT_FILE="$dir/result" \
    MACOS_VM_MEMINFO="$dir/meminfo" MACOS_VM_CGROUP="$dir/group" MACOS_VM_MEMORY_PAUSE=0.1 \
    MACOS_VM_START_PAUSE=0.3 MACOS_VM_LOGIN_PAUSE=0.2 MACOS_VM_IMAGE_KEY=secret \
    "$@" bash "$scripts/boot_macos_vm.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want, for: $*"; }
}
alive() { [ -f "$dir/vm/pid" ] && kill -0 "$(cat "$dir/vm/pid")" 2>/dev/null; }

# --- x64 -------------------------------------------------------------------

run 0 MACOS_VM_LOST_LIMIT=60 MACOS_VM_COPY_LIMIT=77 INPUTS_CPUS=3
alive || fail "no machine runs after a good boot"
has "$dir/result" "dir=$dir/vm"
has "$dir/result" "port=2222"
has "$dir/calls" "hostfwd=tcp:127.0.0.1:2222-:22"
has "$dir/calls" "-smp 3,cores=3"
has "$dir/calls" "key in qemu: none"
ok "a normal boot leaves a machine, its folder and its port, on 127.0.0.1 and without the image's key"
hasnt "$dir/calls" "-sandbox"
run 0 MACOS_VM_LOST_LIMIT=60 MACOS_VM_COPY_LIMIT=77 INPUTS_CPUS=3 QEMU_HELP="-sandbox <arg>"
has "$dir/calls" "-sandbox on,spawn=deny,elevateprivileges=deny"
has "$dir/out" "macos-vm: qemu is sandboxed"
ok "a qemu that has the option is started sandboxed, and one without it is not"
has "$dir/calls" "-b $dir/image/disk.qcow2 $dir/vm/disk.qcow2"
[ "$(cat "$dir"/image/* "$dir"/system/disk.img | cksum)" = "$before" ] || fail "the image changed"
ok "the disk is an overlay and the image stays as it was"
has "$dir/vm/known_hosts" "[127.0.0.1]:2222 ssh-ed25519 AAAAX64"
has "$dir/ssh-words" "StrictHostKeyChecking=yes"
has "$dir/ssh-words" "ServerAliveCountMax=2"
cmp "$dir/key-is-in" "$dir/vm/id_ed25519.pub" || fail "another key was put in"
ok "the host key comes from the image, and the run's key replaces the password"
has "$dir/vm/limits.sh" 'MACOS_VM_COPY_LIMIT:=77'
ok "the limits that were set are kept for the row"

env MACOS_VM_DIR="$dir/vm" bash "$scripts/stop_macos_vm.sh" > "$dir/out"
has "$dir/out" "stopped"
[ ! -f "$dir/vm/pid" ] || fail "the pid file is still there"
env MACOS_VM_DIR="$dir/vm" bash "$scripts/stop_macos_vm.sh" > "$dir/out"
has "$dir/out" "no machine to stop"
ok "stop_macos_vm.sh ends the machine, and a second call is no error"

run 1 QEMU_LIVES=1.5 SSH_DOWN=1
has "$dir/out" "the virtual machine ended before ssh answered"
has "$dir/out" "a line of qemu"
ok "a machine that ends early is red, with the end of qemu's log"
run 1 QEMU_LIVES=0
has "$dir/out" "qemu ended right after its start, by exit code 0; it said: a line of qemu"
run 1 QEMU_DIES=ILL
has "$dir/out" "qemu ended right after its start, by signal ILL; it said: nothing"
run 1 QEMU_REFUSES="no such machine"
has "$dir/out" "by exit code 1; it said: no such machine"
run 1 QEMU_REFUSES="no such machine" QEMU_EXIT=255
has "$dir/out" "by exit code 255; it said: no such machine"
ok "a qemu that does not start is red at once and says why, also when a signal ended it without a word"
run 1 SSH_HANGS=1 MACOS_VM_LOGIN_LIMIT=1 MACOS_VM_TRY_LIMIT=1
has "$dir/out" "ssh did not answer within 1 seconds"
has "$dir/out" "the last screen is $dir/vm/shots/last.png"
if alive; then fail "the machine still runs"; fi
ok "a machine that never answers is red at the limit, names its last screen and is ended"
run 1 PASSWORD_STAYS=1
has "$dir/out" "still takes the image's password"
ok "a guest that keeps the password login is red"
run 1 INPUTS_ARCH=arm64
has "$dir/out" "is an image for x64, and arm64 was asked for"
hasnt "$dir/calls" "qemu "
ok "an image of another arch is red before anything starts"

# --- arm64 -----------------------------------------------------------------

run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm"
has "$dir/calls" "apt libslirp0"
has "$dir/calls" "-M vmapple,uuid=4711,"
has "$dir/calls" "-m 8192M"
has "$dir/calls" "-accel rootstock,monitor=$dir/arm/rootstock.bin,store=$dir/vm/qemu/translated-code,store-size=15G"
has "$dir/calls" "share=on,prealloc=on"
has "$dir/calls" "-device virtconsole,bus=tart.0,chardev=tartversion,name=tart-version-2."
hasnt "$dir/calls" "Config.cpio"
[ "$(cat "$dir/vm/aux.img")" = "the rest" ] || fail "aux.img is not nvram.bin without its first 16 KiB"
ok "the arm64 machine gets the number and the variables of the pulled system"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" CHECK_EXIT=1 CHECK_SAYS="this host's KVM lacks immediate exits"
has "$dir/out" "cannot run an arm64 machine here (exit 1): this host's KVM lacks immediate exits"
hasnt "$dir/calls" "-M vmapple"
ok "a host Rootstock refuses is red with its own sentence, before the machine starts"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" CHECK_EXIT=2 MACOS_VM_TRANSLATED="$dir/elsewhere/code"
has "$dir/calls" "store=$dir/elsewhere/code,"
ok "a processor Rootstock could not test is no refusal, and the translated code goes where it is told"
# qemu makes that file as the machine's user, which holds nothing: its folder is opened to it.
grep -F "rwx -m d:u:997:rwx" "$dir/calls" | grep -E " $dir/elsewhere\$" > /dev/null ||
  fail "the machine's user cannot make the translated code in $dir/elsewhere: $(grep setfacl "$dir/calls")"
hasnt "$dir/out" "no file for its translated code"
ok "the folder of the translated code is opened to the machine's user"
mkdir -p "$dir/shared" && echo "a file of the runner" > "$dir/shared/other"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" MACOS_VM_TRANSLATED="$dir/shared/code"
has "$dir/out" "is opened to the machine's user, so it holds that file alone"
if grep -F "setfacl" "$dir/calls" | grep -E " $dir/shared\$" > /dev/null; then fail "a folder with other files was opened"; fi
ok "a folder that holds anything else is not opened to the machine's user"
# The place the action gives is a folder of its own, not the runner's temporary folder.
grep -F 'MACOS_VM_TRANSLATED: ${{ runner.temp }}/macos-vm-translated/code' "$here/action.yml" > /dev/null ||
  fail "action.yml does not give the translated code a folder of its own"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" \
  QEMU_SAYS="qemu-system-aarch64: warning: rootstock: no translation file: Could not create '/x/code': Permission denied"
has "$dir/out" "::warning::macos-vm: qemu has no file for its translated code, so every start of the machine translates all anew: Could not create '/x/code': Permission denied"
ok "a machine that runs without the file of its translated code says so in the job's log"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" CHECK_EXIT=2
has "$dir/calls" "ssh password admin: cat > /tmp/user.sh"
has "$dir/calls" "ssh password runner: sudo -n true && test -O ~ && test -w ~"
has "$dir/calls" "ssh runner: sw_vers"
has "$dir/vm/known_hosts" "ssh-ed25519 AAAAARM"
ok "admin makes the user runner, whose key is then used"
made() { grep -c -F 'cat > /tmp/user.sh' "$dir/calls"; }
# line_of <words> <n>: the line of the n-th call that holds the words.
line_of() { grep -n -F -- "$1" "$dir/calls" | sed -n "$2p" | cut -d: -f1; }
# The guest answers twice more from the start it was on, as on its way down, then from another.
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" LOSE_USER=1 RESTART_AFTER=3 MACOS_VM_RESTART_LIMIT=60
has "$dir/out" "::warning::macos-vm: the connection was lost while the user runner was made"
has "$dir/out" "macos-vm: the guest started again"
hasnt "$dir/out" "no restart was seen"
[ "$(made)" = 2 ] || fail "the user was not made once more: $(cat "$dir/calls")"
new_start="$(line_of 'sysctl -n kern.bootsessionuuid' 4)"
why="$(line_of 'sysctl -n kern.boottime' 1)"
[ "$new_start" -lt "$why" ] && [ "$why" -lt "$(line_of 'cat > /tmp/user.sh' 2)" ] ||
  fail "the guest was not waited for until it answered from another start: $(cat "$dir/calls")"
ok "a connection lost while the user is made is waited out until the guest started again, then asked why, and the user made again"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" LOSE_USER=1 MACOS_VM_RESTART_LIMIT=1
has "$dir/out" "::warning::macos-vm: no restart was seen in 1 seconds; the user is made again all the same"
hasnt "$dir/out" "the guest started again"
[ "$(made)" = 2 ] || fail "the user was not made once more: $(cat "$dir/calls")"
ok "a guest that never starts again is waited for to the limit, which is said, and the user made again"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" LOSE_USER=2 MACOS_VM_RESTART_LIMIT=1
has "$dir/out" "the user runner could not be made"
[ "$(made)" = 2 ] || fail "not two tries: $(cat "$dir/calls")"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" USER_EXIT=1
has "$dir/out" "the user runner could not be made"
[ "$(made)" = 1 ] || fail "a script that failed was run again: $(cat "$dir/calls")"
hasnt "$dir/out" "the connection was lost"
ok "a connection lost twice is red, and a script that fails is not run again"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" CHECK_EXIT=2
has "$dir/calls" "quiet as runner"
hasnt "$dir/out" "::warning::"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" QUIET_EXIT=1
has "$dir/out" "::warning::macos-vm: not everything"
ok "what a row never needs is switched off, and what cannot be is a warning, never red"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" MACOS_VM_ARM64_BUNDLE=true
has "$dir/calls" "Config.cpio"
ok "the kernel additions are loaded when they are asked for"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" NO_HOST_KEY=1 MACOS_VM_LOGIN_LIMIT=1
has "$dir/out" "ssh did not answer within 1 seconds"
if alive; then fail "the arm64 machine still runs"; fi
ok "an arm64 machine that never answers is red and is ended"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" TOOLS_SLEEP=30 MACOS_VM_ARM64_TOOLS_LIMIT=1
has "$dir/out" "the Command Line Tools were not installed"
ok "tools that hang are red at their limit"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" HOME_EXIT=1
has "$dir/out" "a home that is not its own"
hasnt "$dir/calls" "quiet as"
ok "a user whose home is another's is red at once, before the long steps"

# --- the system the row runs in -------------------------------------------

run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" MACOS_VM_MACOS=26 GUEST_MACOS=26.6.2 GUEST_XCODE=26.5
has "$dir/out" "the row runs in macOS 26.6.2, Xcode 26.5"
env MACOS_VM_DIR="$dir/vm" bash "$scripts/stop_macos_vm.sh" > "$dir/out"
has "$dir/out" "the row ran in macOS 26.6.2, Xcode 26.5"
[ ! -e "$dir/vm/system" ] || fail "the line of this machine is left for the next"
ok "a row is told its macOS and Xcode at the boot and again at its end"
run 1 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" MACOS_VM_MACOS=26 GUEST_MACOS=27.2
has "$dir/out" "the row asks for macOS 26, and the machine runs macOS 27.2"
hasnt "$dir/out" "macos-vm: up"
if alive; then fail "the machine still runs"; fi
ok "a guest of another major version is red before the row"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm"
for drive in aux.img,if=pflash disk.img,if=pflash "aux.img,if=none,id=aux" "disk.img,if=none,id=root"; do
  has "$dir/calls" "file=$dir/vm/$drive,format=raw,cache=unsafe,discard=unmap"
done
ok "every drive of the arm64 machine answers a guest's sync without the runner's disk, and takes its trims"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" MACOS_VM_MACOS=27 NO_XCODE=1
has "$dir/out" "the row runs in macOS 27.2, no Xcode"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm"
hasnt "$dir/out" "the row runs in"
ok "a system without Xcode says so, and a machine held to no version says nothing"

# --- the host's memory -----------------------------------------------------

# memory_says <text>: waits up to 10 s until the watcher wrote the two numbers.
memory_says() {
  local try
  for try in $(seq 1 100); do
    if [ "$(cat "$dir/vm/memory" 2>/dev/null)" = "$1" ]; then return 0; fi  # passes: the numbers are there
    sleep 0.1
  done
  fail "the memory file says '$(cat "$dir/vm/memory" 2>/dev/null)' after $try looks, expected '$1'"
}
for arch in x64 arm64; do
  image="$dir/image"
  if [ "$arch" = arm64 ]; then image="$dir/arm"; fi
  meminfo 15982 14000 0
  run 0 INPUTS_ARCH="$arch" MACOS_VM_IMAGE_DIR="$image"
  memory_says "14000 0"
  meminfo 15982 900 2200
  memory_says "900 2200"
  meminfo 15982 5000 100
  sleep 0.5
  env MACOS_VM_DIR="$dir/vm" bash "$scripts/stop_macos_vm.sh" > "$dir/out"
  has "$dir/out" "the host had 900 MiB free at the least and used 2200 MiB of its swap at the most"
  [ ! -e "$dir/vm/memory" ] || fail "the numbers of this machine are left for the next"
done
ok "the end of a row tells the least free memory and the most swap of its whole time, for both processors"
meminfo 15982 14000 0
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm"
meminfo 15982 700 0
memory_says "700 0"
kill -9 "$(cat "$dir/vm/pid")"
meminfo 15982 9000 40
env PATH="$dir/bin:$PATH" CALLS="$dir/calls" MACOS_VM_MEMINFO="$dir/meminfo" MACOS_VM_CGROUP="$dir/group" \
  MACOS_VM_MEMORY_PAUSE=0.1 MACOS_VM_START_PAUSE=0.3 \
  bash "$scripts/boot_arm64.sh" "$dir/arm" "$dir/system" "$dir/vm" 4 8192 2222 > "$dir/out" 2>&1 || { cat "$dir/out" >&2; fail "the second start failed"; }
memory_says "700 40"
env MACOS_VM_DIR="$dir/vm" bash "$scripts/stop_macos_vm.sh" > "$dir/out"
has "$dir/out" "700 MiB free at the least and used 40 MiB"
ok "a machine that is started twice, as one with a screen is, keeps the numbers of its first start"
run 0 MACOS_VM_MEMINFO="$dir/none"
env MACOS_VM_DIR="$dir/vm" bash "$scripts/stop_macos_vm.sh" > "$dir/out"
hasnt "$dir/out" "MiB free"
ok "a host without these numbers says nothing of them"

meminfo 15982 14000 0
rm -rf "$dir/group"; mkdir "$dir/group"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm"
hasnt "$dir/calls" "sudo tee $dir/group"
[ -z "$(ls "$dir/group")" ] || fail "a guest of 8 GiB on a host of 16 lost the swap"
ok "with less than 9 GiB beside the guest the swap stays allowed"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" INPUTS_MEMORY_MB=6144
has "$dir/out" "9838 MiB stay beside the guest"
[ "$(cat "$dir/group/memory.swap.max")" = 0 ] || fail "the group may use the swap"
[ "$(cat "$dir/group/cgroup.procs")" = "$(cat "$dir/vm/pid")" ] || fail "another process than qemu joined the group"
alive || fail "no machine runs in the group"
ok "with 9 GiB beside it qemu itself runs in a group without swap"
run 0 INPUTS_ARCH=arm64 MACOS_VM_IMAGE_DIR="$dir/arm" INPUTS_MEMORY_MB=6144 NO_GROUP=1
has "$dir/out" "::warning::macos-vm: the host gave no control group"
alive || fail "no machine runs where the host gave no group"
ok "a host that gives no group is a warning, never red"

# --- a guest that does not shut down ---------------------------------------

sleep 60 &
echo "$!" > "$dir/vm/pid"
# --- the watch of the host's memory ---------------------------------------

watchers() { pgrep -f "watch_memory.sh $dir/vm" | wc -l | tr -d ' '; }
run 0 MACOS_VM_MEMORY_PAUSE=30
[ "$(watchers)" = 1 ] || fail "$(watchers) watches of memory run beside one machine"
bash -c 'vm="$1"; source "$2/macos_vm_lib.sh"; MACOS_VM_MEMINFO="$3" MACOS_VM_MEMORY_PAUSE=30 vm_watch_memory' _ "$dir/vm" "$scripts" "$dir/meminfo"
[ "$(watchers)" = 1 ] || fail "a second start left $(watchers) watches"
env MACOS_VM_DIR="$dir/vm" bash "$scripts/stop_macos_vm.sh" > "$dir/out"
[ "$(watchers)" = 0 ] || fail "the watch still runs after stop_macos_vm.sh, and writes into its folder"
ok "the end of a machine ends its watch of memory and waits for it, however long its pause"
run 0

got=0
MACOS_VM_END_LIMIT=1 bash -c 'vm="$1"; source "$2/macos_vm_lib.sh"; vm_wait_end' _ "$dir/vm" "$scripts" || got=$?
[ "$got" = 1 ] || fail "vm_wait_end gave $got for a machine that still runs"
kill "$(cat "$dir/vm/pid")"
wait 2>/dev/null || true
MACOS_VM_END_LIMIT=5 bash -c 'vm="$1"; source "$2/macos_vm_lib.sh"; vm_wait_end' _ "$dir/vm" "$scripts" || fail "vm_wait_end does not see that the machine ended"
ok "a guest that does not shut down in time is told from one that did"
run 0
grep -F "iptables -A CI_GUEST -d 169.254.0.0/16 -j REJECT" "$dir/calls" > /dev/null || fail "the machine's way to link-local is open"
grep -F "sudo --preserve-env=HOME,REIMS_VGPU_WINDOW,REIMS_VGPU_LOG,REIMS_VGPU_LINUX_FLOOR,VK_DRIVER_FILES setpriv --reuid=997 --regid=997 --init-groups -- " "$dir/calls" > /dev/null || fail "qemu does not run under the closed group"
grep -E "^setfacl -m u:997:rw $dir/vm/disk.qcow2$" "$dir/calls" > /dev/null || fail "qemu's disk is not granted to its user"
grep -E "^setfacl -R -m u:997:rX $dir/image$" "$dir/calls" > /dev/null || fail "the image folder is not granted to be read"
if grep -E "^setfacl .*(limits\.sh|id_ed25519|clock\.sh)" "$dir/calls" > /dev/null; then fail "qemu's user was granted a file the runner reads or runs"; fi
if grep -E "^setfacl .*u:997:rwx? [^ ]*/vm$|^setfacl -R -m u:997:rw" "$dir/calls" > /dev/null; then fail "qemu's user may write the state folder"; fi
if grep -F -- "--dport 5555" "$dir/calls" > /dev/null; then fail "the adb port is open with no phone"; fi
run 0 MACOS_VM_ANDROID=true
grep -F "iptables -A CI_GUEST -p tcp -d 127.0.0.1 --dport 5555 -j RETURN" "$dir/calls" > /dev/null || fail "the phone's port is closed"
ok "qemu runs under a group whose way to the host is closed, but for the phone's port beside a phone"
echo "boot_macos_vm_test: all cases pass"
