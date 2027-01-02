#!/usr/bin/env bash
# Tests: build_image.sh fetch_recovery.sh set_boot_timeout.sh install_macos.sh add_user.sh install_tools.sh install_xcode.sh
# Proves the build of the x64 image offline, whole and step by step. The scripts run in a
# copy of their tree. The stubs play the guest: the one of the keyboard writes what the
# recovery system posts, and the one of qemu, a real process, posts the host key when it
# starts without the recovery system. Each step's limit and each refusal is proven too.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
dir="$(mktemp -d)"
clean_up() {
  kill -9 "$(cat "$dir/work/pid" 2>/dev/null)" 2>/dev/null || true
  chmod -R u+w "$dir"
  rm -rf "$dir"
}
trap clean_up EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

# --- the tree and the stubs ------------------------------------------------

scripts="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$scripts" "$dir/ci/tool/ci" "$dir/bin" "$dir/tmp"
cp "$here"/*.sh "$here"/*.py "$here"/*.plist "$scripts/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$root/tool/ci/guard_lib.sh" "$dir/ci/tool/ci/"
printf '#!/usr/bin/env bash\necho "apt $*" >> "$CALLS"\n' > "$dir/ci/tool/ci/apt_install.sh"
printf 'import time\ntime.sleep(60)\n' > "$scripts/serve_guest.py"
cat > "$scripts/type_keys.py" <<'STUB'
import os, signal, sys
# The monitor is in the folder qemu writes, inside the state folder.
folder, text = os.path.dirname(os.path.dirname(sys.argv[1])), sys.argv[2]
with open(os.environ["CALLS"], "a") as calls:
    calls.write("typed " + text + "\n")
if "user.sh" in text:
    os.makedirs(folder + "/posts", exist_ok=True)
    with open(folder + "/posts/written", "w") as written:
        written.write(os.environ.get("USER_SAYS", "files\ndone\n"))
    with open(folder + "/pid") as pid:
        os.kill(int(pid.read()), signal.SIGKILL)
STUB

cat > "$dir/bin/git" <<'STUB'
#!/usr/bin/env bash
echo "git $*" >> "$CALLS"
[ "${3:-}" = checkout ] || { [ "$1" != init ] || mkdir -p "$3"; exit 0; }
mkdir -p "$2/OpenCore"
echo opencore > "$2/OpenCore/OpenCore.qcow2"
echo code > "$2/OVMF_CODE_4M.fd"
echo vars > "$2/OVMF_VARS-1920x1080.fd"
echo 'open("BaseSystem.dmg", "w").write("recovery")' > "$2/fetch-macOS-v2.py"
STUB
printf '#!/usr/bin/env bash\ncp "$3" "$5"\n' > "$dir/bin/dmg2img"
cat > "$dir/bin/qemu-img" <<'STUB'
#!/usr/bin/env bash
echo "qemu-img $*" >> "$CALLS"
case "$1" in
  create) echo "empty disk" > "$5" ;;
  convert) { echo compressed; cat "${@: -2:1}"; } > "${@: -1}" ;;
esac
STUB
cat > "$dir/bin/qemu-system-x86_64" <<'STUB'
#!/usr/bin/env bash
echo "qemu $*" >> "$CALLS"
case "$*" in
  *BaseSystem.img*) ;;
  *) [ -n "${NO_HOST_KEY:-}" ] || echo "ssh-ed25519 AAAAGUEST root@guest" > "$WORK/posts/hostkey" ;;
esac
exec /bin/sleep "${QEMU_LIVES:-60}"
STUB
cat > "$dir/bin/socat" <<'STUB'
#!/usr/bin/env bash
read -r command file
case "$command" in
  screendump) echo picture > "$file" ;;
  quit) kill -9 "$(cat "$WORK/pid")" 2>/dev/null ;;
esac
exit 0
STUB
# A picture's size is what install_macos.sh knows the setup screen by.
printf '#!/usr/bin/env bash\nhead -c "${PICTURE:-30000}" /dev/zero > "${@: -1}"\n' > "$dir/bin/convert"
printf '#!/usr/bin/env bash\nexec /bin/sleep 0.02\n' > "$dir/bin/sleep"
printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' > "$dir/bin/sshpass"
cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
for last; do :; done
echo "ssh $last" >> "$CALLS"
case "$last" in
  "bash -s") cat > /dev/null; /bin/sleep "${TOOLS_SLEEP:-0}" ;;
  *"guest_xcode.sh "* | *runtime.dmg*) cat > /dev/null; /bin/sleep "${XCODE_SLEEP:-0}" ;;
  *"cat > "*) cat > /dev/null ;;
  *shutdown*) [ -n "${STAYS_UP:-}" ] || kill -9 "$(cat "$WORK/pid")"; exit 255 ;;
esac
STUB
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $*" >> "$CALLS"
case "$1" in
  tee) cat > /dev/null ;;
  python3) exec "$@" ;;
  mount) mkdir -p "$3/EFI/OC"; cp "$PLIST" "$3/EFI/OC/config.plist" ;;
  umount) if [ -d "$2/EFI" ]; then cp "$2/EFI/OC/config.plist" "$PLIST"; rm -r "$2/EFI"; fi ;;
esac
STUB
chmod +x "$dir"/bin/*
: > "$dir/kvm"

new_plist() {
  python3 -c 'import plistlib, sys; plistlib.dump({"Misc": {"Boot": {"Timeout": 0, "Other": "kept"}}}, open(sys.argv[1], "wb"))' "$dir/config.plist"
}

# run <expected exit> <script> [VAR=value...] -- [arguments]
run() {
  local want="$1" script="$2" got=0 vars=()
  shift 2
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  : > "$dir/calls"
  env -u RUNNER_ENVIRONMENT -u MACOS_VM_XCODE_DIR PATH="$dir/bin:$PATH" TMPDIR="$dir/tmp" CALLS="$dir/calls" WORK="$dir/work" \
    PLIST="$dir/config.plist" MACOS_VM_KVM="$dir/kvm" MACOS_VM_SETTLE_PAUSE=0 \
    ${vars[@]+"${vars[@]}"} bash "$scripts/$script" "$@" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "$script: exit $got, expected $want"; }
}
# A work folder as fetch_recovery.sh and the web server leave it.
new_work() {
  kill -9 "$(cat "$dir/work/pid" 2>/dev/null)" 2>/dev/null || true
  rm -rf "$dir/work"
  mkdir -p "$dir/work/posts"
}

# --- the whole build -------------------------------------------------------

mkdir -p "$dir/xcodes"
for name in Xcode_16.4.tar.zst Xcode_9.2.xip Xcode_16.10.xip; do echo "$name" | zstd -q -c > "$dir/xcodes/$name"; done
echo runtime > "$dir/xcodes/Simulator_A.dmg"
new_plist
run 0 build_image.sh MACOS_VM_XCODE_DIR="$dir/xcodes" -- "$dir/work" "$dir/image"
[ "$(ls "$dir/image" | tr '\n' ' ')" = "OVMF_CODE.fd OVMF_VARS.fd OpenCore.qcow2 arch disk.qcow2 ssh_host.pub " ] || { ls "$dir/image" >&2; fail "the image folder holds other files"; }
[ "$(cat "$dir/image/arch")" = x64 ] || fail "the image does not say x64"
has "$dir/image/disk.qcow2" "compressed"
has "$dir/image/ssh_host.pub" "AAAAGUEST"
[ ! -w "$dir/image/disk.qcow2" ] || [ "$(id -u)" = 0 ] || fail "the image can be written to"
ok "the whole build ends with an image folder of the six files, read only"
has "$dir/calls" "fetch -q --depth 1 https://github.com/kholia/OSX-KVM 4c378a4b5e0b219783683012bec680325eb40719"
ok "OSX-KVM comes at its pinned commit"
python3 -c 'import plistlib, sys; b = plistlib.load(open(sys.argv[1], "rb"))["Misc"]["Boot"]; sys.exit(b != {"Timeout": 20, "Other": "kept"})' "$dir/config.plist" || fail "the boot menu's timeout is not 20, or more was changed"
ok "the boot menu gets its 20 seconds and nothing else changes"
[ "$(grep '^typed' "$dir/calls")" = "typed curl -s http://10.0.2.2:8000/install.sh | sh
typed curl -s http://10.0.2.2:8000/user.sh | sh" ] || fail "other commands were typed into the recovery system"
[ "$(grep -o 'guest_xcode.sh .*' "$dir/calls" | tr '\n' ',')" = "guest_xcode.sh 9.2 xip,guest_xcode.sh 16.4 tar,guest_xcode.sh 16.10 xip," ] || { cat "$dir/calls" >&2; fail "the Xcodes went in another order"; }
has "$dir/calls" "simctl runtime add"
ok "the Xcodes go in from the oldest to the newest, then the simulator runtime"
if [ -f "$dir/work/server.pid" ] && kill -0 "$(cat "$dir/work/server.pid")" 2>/dev/null; then fail "the web server still runs"; fi
ok "the web server ends with the build"
run 1 build_image.sh -- "$dir/work" "$dir/image"
has "$dir/out" "is already there"
ok "an image that is there is not overwritten"

# --- the steps, when they go wrong -----------------------------------------

new_work
run 1 install_macos.sh PICTURE=500 MACOS_VM_INSTALL_LIMIT=2 -- "$dir/work"
has "$dir/out" "the setup screen did not come within 2 seconds"
ok "an installation with no setup screen is red at its limit"
new_work
run 1 install_macos.sh PICTURE=500 QEMU_LIVES=2 -- "$dir/work"
has "$dir/out" "ended while macOS was installed"
ok "a machine that ends during the installation is red"
new_work
run 1 add_user.sh USER_SAYS="no data volume" -- "$dir/work"
has "$dir/out" "no data volume"
has "$dir/out" "did not write the user's setup"
ok "a recovery system that could not write the user's setup is red, with what it said"

new_work
run 1 install_tools.sh NO_HOST_KEY=1 MACOS_VM_FIRST_LIMIT=1 -- "$dir/work"
has "$dir/out" "did not make the user within 1 seconds"
ok "a first start that makes no user is red at its limit"
new_work
run 1 install_tools.sh TOOLS_SLEEP=30 MACOS_VM_TOOLS_LIMIT=1 -- "$dir/work"
has "$dir/out" "the Command Line Tools were not installed"
ok "tools that hang are red at their limit"
new_work
run 1 install_tools.sh STAYS_UP=1 MACOS_VM_END_LIMIT=1 -- "$dir/work"
has "$dir/out" "did not shut down, so its disk may not be whole"
ok "a guest that does not shut down gives no image"

echo 2222 > "$dir/work/port"
run 0 install_xcode.sh -- "$dir/work"
has "$dir/out" "the image has no Xcode"
[ ! -s "$dir/calls" ] || fail "something was sent to the guest with no folder of archives"
ok "with no folder of archives the image keeps the Command Line Tools alone"
run 1 install_xcode.sh MACOS_VM_XCODE_DIR="$dir/xcodes" XCODE_SLEEP=30 MACOS_VM_XCODE_LIMIT=1 -- "$dir/work"
has "$dir/out" "Xcode 9.2 was not installed"
ok "an Xcode that hangs is red at its limit"
mkdir -p "$dir/none" "$dir/bad"
run 1 install_xcode.sh MACOS_VM_XCODE_DIR="$dir/none" -- "$dir/work"
has "$dir/out" "holds no Xcode_"
: > "$dir/bad/Xcode_beta.xip"
run 1 install_xcode.sh MACOS_VM_XCODE_DIR="$dir/bad" -- "$dir/work"
has "$dir/out" "names no version"
ok "a folder with no archive, or one with no version in its name, is refused"
echo "build_image_test: all cases pass"
