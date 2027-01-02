#!/usr/bin/env bash
# Boots a pinned old Linux in a virtual machine under KVM and waits for ssh.
#
# The linux-vm capability's logic: action.yml only passes its inputs here.
# A package states a Linux floor (Ubuntu 20.04) that no hosted runner is old
# enough to give, and a container shares the host's kernel, so the floor's own
# kernel and C library run in a virtual machine. GitHub's standard Linux
# runners expose KVM (changelog of 2024-04-02), which makes it fast enough.
#
# What it does, in order: opens /dev/kvm to the job's user with a udev rule
# when it is there and closed, and refuses when it is missing or stays closed
# (before anything is downloaded); installs qemu through tool/ci/apt_install.sh;
# downloads the pinned image through tool/fetch_verified.sh (address and sha256
# in tool/versions.env); makes a copy-on-write overlay of it grown to 20 GB;
# makes an ssh key pair for this run and a NoCloud seed that creates the user
# `runner` with that key, passwordless sudo and no password login; starts qemu
# as a daemon with user-mode networking, the guest's port 22 forwarded from
# 127.0.0.1 only; waits for ssh; prints the guest's kernel and C library.
#
# Everything lives in the state folder: image.img, overlay.qcow2, seed.img,
# id_ed25519, ssh_host_ed25519_key (the guest's host key, made here and installed by the
# seed), known_hosts (the guest's key, written before the guest boots), ssh_config,
# qemu.pid, console.log. run_in_vm.sh and stop_vm.sh read the same folder.
#
# Input by environment:
#   INPUTS_IMAGE          the image's name; ubuntu-20.04 is the only known one
#                         (default ubuntu-20.04)
#   LINUX_VM_DIR          the state folder (default $RUNNER_TEMP/linux-vm, else
#                         $TMPDIR/linux-vm, else /tmp/linux-vm)
#   INPUTS_CPUS           virtual CPUs (default 2)
#   INPUTS_MEMORY_MB      memory in MB (default 4096)
#   LINUX_VM_PORT         the host port forwarded to the guest's ssh (default 2222)
#   RESULT_FILE           when set, a file that gets two lines at the end,
#                         dir=<state folder> and port=<port>
# Overrides for the offline test (boot_vm_test.sh); each default is what a runner uses:
#   LINUX_VM_KVM          the kvm device (default /dev/kvm)
#   LINUX_VM_FETCH        the download script (default tool/fetch_verified.sh)
#   LINUX_VM_APT_INSTALL          the package script (default tool/ci/apt_install.sh)
#   LINUX_VM_SSH_LIMIT    seconds to wait for ssh (block below, default 300)
#   LINUX_VM_SSH_PAUSE    seconds between two tries (block below, default 5)
#
# Usage: boot_vm.sh
: "${LINUX_VM_SSH_LIMIT:=300}"   # seconds the guest may take to answer ssh
: "${LINUX_VM_SSH_PAUSE:=5}"     # seconds between two tries of ssh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/../../../tool/ci/guard_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/versions.env"

image_name="${INPUTS_IMAGE:-ubuntu-20.04}"
dir="${LINUX_VM_DIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/linux-vm}"
cpus="${INPUTS_CPUS:-2}"
memory="${INPUTS_MEMORY_MB:-4096}"
port="${LINUX_VM_PORT:-2222}"
kvm="${LINUX_VM_KVM:-/dev/kvm}"
fetch="${LINUX_VM_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
apt="${LINUX_VM_APT_INSTALL:-$CI_ROOT/tool/ci/apt_install.sh}"

case "$image_name" in
  ubuntu-20.04)
    image_url="$LINUX_VM_UBUNTU_2004_URL"
    image_sha="$LINUX_VM_UBUNTU_2004_SHA256" ;;
  *)
    echo "::error::linux-vm: unknown image '$image_name'; the known names: ubuntu-20.04" >&2
    exit 1 ;;
esac

for pair in "INPUTS_CPUS=$cpus" "INPUTS_MEMORY_MB=$memory" "LINUX_VM_PORT=$port"; do
  case "${pair#*=}" in
    ''|*[!0-9]*) echo "::error::linux-vm: ${pair%%=*} must be a whole number, got '${pair#*=}'" >&2; exit 1 ;;
  esac
done

# A hosted runner has the device, owned by root and closed to the job's user.
# This rule opens it, the same one capabilities/hw-accel writes for the
# Android emulator.
if [ -e "$kvm" ] && [ ! -w "$kvm" ]; then
  echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
  sudo udevadm control --reload-rules
  sudo udevadm trigger --name-match=kvm
  sudo udevadm settle
fi
if [ ! -w "$kvm" ]; then
  echo "::error::linux-vm: $kvm is missing or not writable (a closed device was tried with the udev rule first): this runner gives no KVM, so the virtual machine would run at a crawl" >&2
  exit 1
fi

bash "$apt" acl qemu-system-x86 qemu-utils cloud-image-utils

mkdir -p "$dir"
bash "$fetch" "$image_url" "$image_sha" "$dir/image.img"

rm -f "$dir/overlay.qcow2"
qemu-img create -f qcow2 -F qcow2 -b "$dir/image.img" "$dir/overlay.qcow2" 20G

rm -f "$dir/id_ed25519" "$dir/id_ed25519.pub" "$dir/known_hosts" "$dir/qemu.pid" "$dir/console.log"
ssh-keygen -q -t ed25519 -N "" -C "linux-vm" -f "$dir/id_ed25519"
chmod 600 "$dir/id_ed25519"
public_key="$(cat "$dir/id_ed25519.pub")"

# The guest's host key is made here, so the known_hosts entry exists before the guest
# boots: the seed installs the private half in the guest's sshd.
host_key="$dir/ssh_host_ed25519_key"
rm -f "$host_key" "$host_key.pub"
ssh-keygen -q -t ed25519 -N "" -C "linux-vm-host" -f "$host_key"
chmod 600 "$host_key"
host_pub="$(cut -d' ' -f1-2 "$host_key.pub")"

cat > "$dir/user-data" <<USERDATA
#cloud-config
users:
  - name: runner
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: true
    ssh_authorized_keys:
      - $public_key
ssh_pwauth: false
ssh_keys:
  ed25519_private: |
$(sed 's/^/    /' "$host_key")
  ed25519_public: $host_pub
USERDATA
printf 'instance-id: linux-vm-%s\nlocal-hostname: linux-vm\n' "$image_name" > "$dir/meta-data"
cloud-localds "$dir/seed.img" "$dir/user-data" "$dir/meta-data"

cat > "$dir/ssh_config" <<SSHCONFIG
Host linux-vm
  HostName 127.0.0.1
  Port $port
  User runner
  IdentityFile $dir/id_ed25519
  IdentitiesOnly yes
  UserKnownHostsFile $dir/known_hosts
  StrictHostKeyChecking yes
  BatchMode yes
  ConnectTimeout 5
  LogLevel ERROR
SSHCONFIG
printf '%s\n' "$port" > "$dir/port"
printf '[127.0.0.1]:%s %s\n' "$port" "$host_pub" > "$dir/known_hosts"

# The guest runs the package's code, so qemu runs as a user that holds nothing, whose new
# connections to the host and to link-local are refused. It writes the files below alone.
net_user="$(bash "$here/../../../tool/ci/close_host.sh")"
: > "$dir/qemu.pid"
: > "$dir/console.log"
bash "$here/../../../tool/ci/grant_access.sh" "${net_user%:*}" --read "$dir/image.img" \
  --write "$dir/overlay.qcow2" --write "$dir/seed.img" --write "$dir/qemu.pid" --write "$dir/console.log"

echo "linux-vm: starting $image_name ($cpus CPUs, $memory MB, ssh on 127.0.0.1:$port)"
sudo setpriv --reuid="${net_user%:*}" --regid="${net_user#*:}" --init-groups -- qemu-system-x86_64 \
  -enable-kvm -cpu host -smp "$cpus" -m "$memory" \
  -display none -daemonize -pidfile "$dir/qemu.pid" -serial "file:$dir/console.log" \
  -drive "file=$dir/overlay.qcow2,if=virtio,format=qcow2" \
  -drive "file=$dir/seed.img,if=virtio,format=raw" \
  -netdev "user,id=net0,ipv6=off,hostfwd=tcp:127.0.0.1:$port-:22" \
  -device virtio-net-pci,netdev=net0

# Every connection, this probe included, verifies the host key the seed installed.
# ssh answers 255 while the guest refuses connections: that is not yet, so the
# probe maps every failure to 1, and wait_until keeps looking.
ssh_answers() {
  ssh -F "$dir/ssh_config" linux-vm true >/dev/null 2>&1 || return 1
}

if ! WAIT_SUBJECT=linux-vm wait_until "$LINUX_VM_SSH_LIMIT" "$LINUX_VM_SSH_PAUSE" ssh_answers; then
  echo "::error::linux-vm: ssh did not answer within $LINUX_VM_SSH_LIMIT seconds; the end of the console log:" >&2
  tail -n 50 "$dir/console.log" >&2 || true
  exit 1
fi

# ssh answers while cloud-init still writes the guest's files, /etc/apt/sources.list among them, and
# an apt that reads half a list fails. Its own errors (1) and warnings (2) are not this row's.
settled=0
BOUNDED_SUBJECT=linux-vm bounded "$LINUX_VM_SSH_LIMIT" guarded ssh -F "$dir/ssh_config" linux-vm 'cloud-init status --wait > /dev/null' || settled=$?
case "$settled" in
  0 | 1 | 2) ;;
  *) echo "::error::linux-vm: cloud-init did not finish in the guest (exit $settled)" >&2; exit 1 ;;
esac

echo "linux-vm: up"
guarded ssh -F "$dir/ssh_config" linux-vm 'uname -r; ldd --version | sed -n 1p'

write_result dir "$dir"
write_result port "$port"
