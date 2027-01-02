#!/usr/bin/env bash
# Tests: boot_vm.sh stop_vm.sh
# Proves boot_vm.sh and stop_vm.sh offline. Nothing is downloaded, installed or
# started: stubs on PATH stand in for qemu-system-x86_64, qemu-img,
# cloud-localds, ssh-keygen and ssh, and boot_vm.sh's own overrides stand in for the
# download script, the package script, the kvm device and the ssh wait. Covers:
#   boot    the qemu call (kvm, overlay, seed, the forward on 127.0.0.1 only),
#           the order of the steps, the guest's kernel and C library printed,
#           the result file, the key's mode, the CPU, memory and port inputs
#   seed    the public key in it, no password, passwordless sudo
#   refusal an unknown image, a bad number, no kvm (before any download), a
#           failed download (before qemu), ssh that never answers (with the
#           console log's tail)
#   stop    the machine ended by its pid file, and no error when it is gone
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../../.."
# shellcheck source=/dev/null
source "$root/tool/versions.env"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -----------------------------------------------------------

cat > "$dir/bin/qemu-system-x86_64" <<'STUB'
#!/usr/bin/env bash
echo "qemu $*" >> "$CALLS"
while [ $# -gt 0 ]; do
  case "$1" in
    -pidfile) echo 4242 > "$2" ;;
    -serial) printf 'console line one\nconsole line two\n' > "${2#file:}" ;;
  esac
  shift
done
STUB
cat > "$dir/bin/qemu-img" <<'STUB'
#!/usr/bin/env bash
echo "qemu-img $*" >> "$CALLS"
# create -f qcow2 -F qcow2 -b <base> <overlay> <size>
: > "${@: -2:1}"
STUB
cat > "$dir/bin/cloud-localds" <<'STUB'
#!/usr/bin/env bash
echo "cloud-localds $*" >> "$CALLS"
cat "$2" "$3" > "$1"
STUB
cat > "$dir/bin/ssh-keygen" <<'STUB'
#!/usr/bin/env bash
echo "ssh-keygen $*" >> "$CALLS"
while [ $# -gt 0 ]; do
  if [ "$1" = -f ]; then key="$2"; fi
  shift
done
echo "PRIVATE KEY" > "$key"
echo "ssh-ed25519 AAAATESTKEY linux-vm" > "$key.pub"
STUB
# ssh answers like a guest that is up, unless SSH_DOWN is set.
cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh $*" >> "$CALLS"
[ -z "${SSH_DOWN:-}" ] || exit 255
case "$*" in
  *"cloud-init status --wait"*) exit "${CLOUD_INIT_EXIT:-0}" ;;
  *"uname -r"*) printf '5.4.0-stub\nldd (Ubuntu GLIBC 2.31-0ubuntu9) 2.31\n' ;;
esac
STUB
cat > "$dir/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2 $3" >> "$CALLS"
[ -z "${FETCH_FAIL:-}" ] || { echo "download failed: $1" >&2; exit 1; }
: > "$3"
STUB
cat > "$dir/apt.sh" <<'STUB'
#!/usr/bin/env bash
echo "apt $*" >> "$CALLS"
STUB
# The machine's way to the host is closed (tool/ci/close_host.sh): sudo runs its
# words, and setpriv what stands after --.
printf '#!/usr/bin/env bash\nexec "$@"\n' > "$dir/bin/sudo"
printf '#!/usr/bin/env bash\necho "setpriv $*" >> "$CALLS"\nwhile [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n' > "$dir/bin/setpriv"
printf '#!/usr/bin/env bash\necho "ci-guest:x:997:"\n' > "$dir/bin/getent"
# The machine's user is made and granted by these (close_host.sh, grant_access.sh).
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/useradd"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/usermod"
printf '#!/usr/bin/env bash\n[ -z "${CALLS:-}" ] || echo "setfacl $*" >> "$CALLS"\n' > "$dir/bin/setfacl"
chmod +x "$dir/bin/useradd" "$dir/bin/usermod" "$dir/bin/setfacl"
printf '#!/usr/bin/env bash\necho "iptables $*" >> "$CALLS"\n[ "$1" != -C ] || exit 1\n' > "$dir/bin/iptables"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/groupadd"
chmod +x "$dir"/bin/* "$dir/fetch.sh" "$dir/apt.sh"
: > "$dir/kvm"

# --- running the script --------------------------------------------------

# run <expected exit> [VAR=value...]: runs boot_vm.sh with a fresh state folder.
# Output in $dir/out, the calls in $dir/calls, the state folder is $dir/state.
run() {
  local want="$1" got=0
  shift
  rm -rf "$dir/state" "$dir/result"; : > "$dir/calls"; : > "$dir/out"
  env CALLS="$dir/calls" PATH="$dir/bin:$PATH" LINUX_VM_DIR="$dir/state" LINUX_VM_KVM="$dir/kvm" \
    LINUX_VM_FETCH="$dir/fetch.sh" LINUX_VM_APT_INSTALL="$dir/apt.sh" LINUX_VM_SSH_PAUSE=0 \
    RESULT_FILE="$dir/result" "$@" bash "$here/boot_vm.sh" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
line_of() { grep -n -F -- "$2" "$1" | sed -n 1p | cut -d: -f1; }

# --- the wait for cloud-init ----------------------------------------------

run 0 CLOUD_INIT_EXIT=2
has "$dir/out" "linux-vm: up"
run 1 CLOUD_INIT_EXIT=255
has "$dir/out" "::error::linux-vm: cloud-init did not finish in the guest (exit 255)"
hasnt "$dir/out" "linux-vm: up"
ok "the guest is up only once cloud-init has finished: a warning of its own passes, a wait that fails does not"

# --- a normal boot -------------------------------------------------------

run 0
has "$dir/calls" "apt acl qemu-system-x86 qemu-utils cloud-image-utils"
has "$dir/calls" "fetch $LINUX_VM_UBUNTU_2004_URL $LINUX_VM_UBUNTU_2004_SHA256 $dir/state/image.img"
ok "the packages are installed and the pinned image is fetched with its pinned hash"
has "$dir/calls" "qemu-img create -f qcow2 -F qcow2 -b $dir/state/image.img $dir/state/overlay.qcow2 20G"
ok "the overlay is made over the image and grown to 20 GB"
qemu_call="$(grep '^qemu ' "$dir/calls")"
for want in "-enable-kvm" "-cpu host" "-smp 2" "-m 4096" "-display none" "-daemonize" "-pidfile $dir/state/qemu.pid" \
            "-serial file:$dir/state/console.log" "file=$dir/state/overlay.qcow2,if=virtio,format=qcow2" \
            "file=$dir/state/seed.img,if=virtio,format=raw" "user,id=net0,ipv6=off,hostfwd=tcp:127.0.0.1:2222-:22"; do
  case "$qemu_call" in *"$want"*) ;; *) fail "the qemu call lacks: $want ($qemu_call)" ;; esac
done
ok "the qemu call has kvm, the overlay, the seed, a daemon with pid file and console log, and the defaults"
for forward in $(printf '%s\n' "$qemu_call" | grep -o 'hostfwd=[^ ,]*'); do
  case "$forward" in hostfwd=tcp:127.0.0.1:*) ;; *) fail "a forward binds more than 127.0.0.1: $forward" ;; esac
done
ok "every forward is bound to 127.0.0.1"
has "$dir/calls" "iptables -A CI_GUEST -d 169.254.0.0/16 -j REJECT"
has "$dir/calls" "setpriv --reuid=997 --regid=997 --init-groups -- qemu-system-x86_64"
ok "qemu runs under the group whose way to the host is closed"
a="$(line_of "$dir/calls" "apt ")"; b="$(line_of "$dir/calls" "fetch ")"
c="$(line_of "$dir/calls" "qemu-img ")"; d="$(line_of "$dir/calls" "cloud-localds ")"; e="$(line_of "$dir/calls" "qemu ")"
[ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ] && [ "$d" -lt "$e" ] || fail "wrong order: $a $b $c $d $e"
ok "install, fetch, overlay, seed, qemu: in that order"
has "$dir/out" "5.4.0-stub"
has "$dir/out" "ldd (Ubuntu GLIBC 2.31-0ubuntu9) 2.31"
ok "the guest's kernel and C library are printed"
has "$dir/result" "dir=$dir/state"
has "$dir/result" "port=2222"
ok "the result file names the state folder and the port"
[ "$(ls -l "$dir/state/id_ed25519" | cut -c1-10)" = "-rw-------" ] || fail "the private key is not mode 600"
ok "the private key is mode 600"
has "$dir/state/ssh_config" "Port 2222"
has "$dir/state/ssh_config" "StrictHostKeyChecking yes"
has "$dir/state/ssh_config" "UserKnownHostsFile $dir/state/known_hosts"
has "$dir/state/known_hosts" "[127.0.0.1]:2222 ssh-ed25519 AAAATESTKEY"
has "$dir/calls" "ssh -F $dir/state/ssh_config linux-vm true"
hasnt "$dir/calls" "accept-new"
ok "the guest's host key is known before it boots, and every connection verifies it"

# --- the seed ------------------------------------------------------------

has "$dir/calls" "cloud-localds $dir/state/seed.img $dir/state/user-data $dir/state/meta-data"
has "$dir/state/seed.img" "ssh-ed25519 AAAATESTKEY linux-vm"
has "$dir/state/seed.img" "name: runner"
has "$dir/state/seed.img" "sudo: ALL=(ALL) NOPASSWD:ALL"
has "$dir/state/seed.img" "lock_passwd: true"
has "$dir/state/seed.img" "ssh_pwauth: false"
has "$dir/state/seed.img" "ssh_keys:"
has "$dir/state/seed.img" "    PRIVATE KEY"
has "$dir/state/seed.img" "  ed25519_public: ssh-ed25519 AAAATESTKEY"
ok "the seed installs the guest's host key"
if grep -E '^ *(passwd|plain_text_passwd|hashed_passwd):|chpasswd' "$dir/state/seed.img" >/dev/null; then fail "the seed sets a password"; fi
ok "the seed makes user runner with the run's public key, passwordless sudo and no password login"

# --- the inputs ----------------------------------------------------------

run 0 INPUTS_CPUS=3 INPUTS_MEMORY_MB=1024 LINUX_VM_PORT=3333
has "$dir/calls" "-smp 3"
has "$dir/calls" "-m 1024"
has "$dir/calls" "hostfwd=tcp:127.0.0.1:3333-:22"
has "$dir/result" "port=3333"
has "$dir/state/ssh_config" "Port 3333"
ok "CPUs, memory and port come from the inputs"

# --- refusals ------------------------------------------------------------

run 1 INPUTS_IMAGE=ubuntu-18.04
has "$dir/out" "unknown image 'ubuntu-18.04'"
has "$dir/out" "ubuntu-20.04"
[ ! -s "$dir/calls" ] || fail "an unknown image ran something"
ok "an unknown image is refused with the known names, before anything runs"

run 1 LINUX_VM_PORT=22x
has "$dir/out" "LINUX_VM_PORT must be a whole number"
[ ! -s "$dir/calls" ] || fail "a bad number ran something"
ok "a number that is not a whole number is refused"

run 1 LINUX_VM_KVM="$dir/no-such-device"
has "$dir/out" "no-such-device is missing or not writable"
[ ! -s "$dir/calls" ] || { cat "$dir/calls" >&2; fail "no kvm: something ran before the refusal"; }
ok "no kvm stops before the install and the download"

run 1 FETCH_FAIL=1
has "$dir/out" "download failed"
if grep '^qemu' "$dir/calls" >/dev/null; then fail "qemu ran after a failed download"; fi
hasnt "$dir/calls" "cloud-localds"
[ ! -e "$dir/result" ] || fail "a result file after a failed download"
ok "a failed download stops before the overlay and qemu"

run 1 SSH_DOWN=1 LINUX_VM_SSH_LIMIT=0
has "$dir/out" "ssh did not answer within 0 seconds"
has "$dir/out" "console line two"
[ ! -e "$dir/result" ] || fail "a result file after ssh never answered"
ok "ssh that never answers gives up and prints the console log's tail"

# --- stop ----------------------------------------------------------------

mkdir -p "$dir/stop"
( sleep 60 >/dev/null 2>&1 & echo $! > "$dir/stop/qemu.pid" )
pid="$(cat "$dir/stop/qemu.pid")"
kill -0 "$pid" 2>/dev/null || fail "the stub machine did not start"
LINUX_VM_DIR="$dir/stop" bash "$here/stop_vm.sh" > "$dir/out" 2>&1 || { cat "$dir/out" >&2; fail "stop_vm.sh failed"; }
if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid"; fail "stop_vm.sh left the machine running"; fi
[ ! -e "$dir/stop/qemu.pid" ] || fail "stop_vm.sh left the pid file"
ok "stop ends the machine by its pid file"
LINUX_VM_DIR="$dir/stop" bash "$here/stop_vm.sh" > "$dir/out" 2>&1 || fail "stop_vm.sh failed with no pid file"
echo 999999 > "$dir/stop/qemu.pid"
LINUX_VM_DIR="$dir/stop" bash "$here/stop_vm.sh" > "$dir/out" 2>&1 || fail "stop_vm.sh failed with a gone machine"
ok "stop is no error when the machine is gone or was never started"
echo "boot_vm_test: all cases pass"
