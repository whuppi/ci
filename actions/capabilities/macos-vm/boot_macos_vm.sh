#!/usr/bin/env bash
# Boots a ready macOS image in a virtual machine and waits for ssh.
#
# The image folder is only read, so every boot starts from the same bytes. x64 runs
# under KVM, the same machine on Intel and AMD hosts (macos_vm_lib.sh): the disk and
# OpenCore each get a qcow2 overlay in the state folder, and the firmware's variables are
# copied there. arm64 is translated under KVM and slower (boot_arm64.sh): its image
# folder holds the emulator, and the system comes from a folder of its own, whose disk is
# copied, since that machine opens the disk twice and takes no overlay.
#
# ssh is forwarded from 127.0.0.1 only, and the guest's host key is checked: x64 has it in
# the image, arm64 reads it at the first answer (add_user_arm64.sh, which also makes the
# user). The first login uses a password; it installs a key made for this run and turns
# that login off.
#
# On failure it names the last screen, prints the end of qemu's log and ends the
# machine. prepare_host.sh must have run on this host.
#
# Input by environment:
#   MACOS_VM_IMAGE_DIR    the image folder (default $RUNNER_TEMP/macos-vm-image)
#   MACOS_VM_SYSTEM_DIR   arm64 only: the pulled system (default $RUNNER_TEMP/macos-vm-system)
#   MACOS_VM_DIR          the state folder (default $RUNNER_TEMP/macos-vm)
#   INPUTS_ARCH           x64 or arm64 (default x64); the image must be of that arch
#   INPUTS_CPUS           virtual CPUs (default 4)
#   MACOS_VM_MACOS        arm64 only: the major version the guest must answer, as
#                         system_choice.sh gives it; empty holds it to none
#   INPUTS_MEMORY_MB      memory in MB (default 12288 for x64, 8192 for arm64 and beside
#                         a phone)
#   MACOS_VM_ANDROID      true when an Android phone will run on the host beside the machine;
#                         guest and false leave the machine all of its own memory
#   MACOS_VM_SCREEN       arm64 only: none, device or login, as screen_level.sh decides it
#                         (default none). With a screen the machine is started twice
#                         (screen_arm64.sh) and gets 6144 MB, since the host draws the
#                         screen on its processors and needs the rest
#   MACOS_VM_PORT         the host port forwarded to the guest's ssh (default 2222)
#   MACOS_VM_*_LIMIT      the time limits macos_vm_lib.sh and run_row_in_macos_vm.sh
#                         declare; the ones set here are kept in the state folder, where
#                         run_row_in_macos_vm.sh reads them
#   IOS_SIMULATOR_SCALE   what the ios-simulator capability multiplies its limits by in
#                         the guest; kept in the state folder too
#   RESULT_FILE           when set, a file that gets dir=<state folder> and port=<port>
#
# Usage: boot_macos_vm.sh
set -euo pipefail

# The machine and what runs in it never see the image's key.
unset MACOS_VM_IMAGE_KEY
here="$(cd "$(dirname "$0")" && pwd)"
temp="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
image="${MACOS_VM_IMAGE_DIR:-$temp/macos-vm-image}"
mkdir -p "${MACOS_VM_DIR:-$temp/macos-vm}"
vm="$(cd "${MACOS_VM_DIR:-$temp/macos-vm}" && pwd)"
source "$here/macos_vm_lib.sh"
arch="${INPUTS_ARCH:-x64}"
cpus="${INPUTS_CPUS:-4}"
memory="${INPUTS_MEMORY_MB:-}"
if [ -z "$memory" ]; then
  if [ "$arch" = arm64 ] || [ "${MACOS_VM_ANDROID:-false}" = true ]; then memory=8192; else memory=12288; fi
fi
port="${MACOS_VM_PORT:-2222}"
screen="${MACOS_VM_SCREEN:-none}"
case "$screen" in
  none) ;;
  device | login)
    [ "$arch" = arm64 ] || vm_fail "a screen ($screen) is given to the arm64 machine only; the x64 machine has its display in its image"
    # The translator takes up to 3.3 GB beside the guest and the drawing 0.6, and a host
    # that swaps the guest's memory to its disk stops the whole guest until it is read back.
    [ "${MACOS_VM_ANDROID:-false}" != true ] || vm_fail "a row with a screen ($screen) and an Android phone does not fit into this host's memory"
    if [ -z "${INPUTS_MEMORY_MB:-}" ]; then memory=6144; fi ;;
  *) vm_fail "MACOS_VM_SCREEN is none, device or login, got '$screen'" ;;
esac

vm_need_numbers "INPUTS_CPUS=$cpus" "INPUTS_MEMORY_MB=$memory" "MACOS_VM_PORT=$port" \
  "MACOS_VM_LOGIN_LIMIT=$MACOS_VM_LOGIN_LIMIT" "MACOS_VM_TRY_LIMIT=$MACOS_VM_TRY_LIMIT" \
  "MACOS_VM_LOST_LIMIT=$MACOS_VM_LOST_LIMIT"
found="$(image_arch "$image")"
[ "$found" = "$arch" ] || vm_fail "$image is an image for $found, and $arch was asked for"
while IFS= read -r name; do
  [ -f "$image/$name" ] || vm_fail "$image holds no $name; fetch_image.sh makes the image folder"
done < <(image_files "$arch")
system="${MACOS_VM_SYSTEM_DIR:-$temp/macos-vm-system}"
if [ "$arch" = arm64 ]; then
  for name in disk.img nvram.bin config.json digest; do
    [ -f "$system/$name" ] || vm_fail "$system holds no $name; pull_tart_image.sh makes that folder"
  done
fi
image="$(cd "$image" && pwd)"
if vm_alive; then vm_fail "a virtual machine already runs in $vm; stop_macos_vm.sh ends it"; fi

rm -rf "$vm/shots"
rm -f "$vm/disk.qcow2" "$vm/OpenCore.qcow2" "$vm/OVMF_VARS.fd" "$vm/disk.img" "$vm/aux.img" "$vm/memory" "$vm/system" \
  "$vm/serial.log" "$vm/id_ed25519" "$vm/id_ed25519.pub" "$vm/known_hosts"
{
  env | awk -F= '/^MACOS_VM_[A-Z0-9_]+_LIMIT=[0-9]+$/ { print ": \"${" $1 ":=" $2 "}\"" }'
  printf 'export IOS_SIMULATOR_SCALE=%q\n' "${IOS_SIMULATOR_SCALE:-1}"
} > "$vm/limits.sh"
ssh-keygen -q -t ed25519 -N "" -C macos-vm -f "$vm/id_ed25519"

# The guest runs the package's code, so qemu and every restart of it run as a user that
# holds nothing, whose way to the host is closed, but for the ports of a phone that
# runs beside it (android-emulator/phone_user.sh), which runs as that user too. It
# reads the image folder and writes its own files alone.
phone_ports=()
if [ "${MACOS_VM_ANDROID:-false}" = true ]; then
  source "$here/../android-emulator/phone_user.sh"
  read -r -a phone_ports <<< "$(phone_host_ports)"
fi
VM_NET_USER="$(bash "$here/../../../tool/ci/close_host.sh" ${phone_ports[@]+"${phone_ports[@]}"})"
export VM_NET_USER VM_READ_DIRS="$image"

echo "macos-vm: starting $arch ($cpus CPUs, $memory MB, ssh on 127.0.0.1:$port)"
if [ "$arch" = arm64 ]; then
  cp --reflink=auto --sparse=always "$system/disk.img" "$vm/disk.img"
  bash "$here/boot_arm64.sh" "$image" "$system" "$vm" "$cpus" "$memory" "$port"
  bash "$here/add_user_arm64.sh" "$vm" || vm_give_up "the arm64 machine did not come up; the lines above say why"
else
  for name in disk OpenCore; do
    qemu-img create -q -f qcow2 -F qcow2 -b "$image/$name.qcow2" "$vm/$name.qcow2"
  done
  cp "$image/OVMF_VARS.fd" "$vm/OVMF_VARS.fd"
  chmod u+w "$vm/OVMF_VARS.fd"
  vm_args "$cpus" "$memory" "$port" "$image/OVMF_CODE.fd" "$vm/OVMF_VARS.fd" "$vm/OpenCore.qcow2"
  # Where the qemu here has the option, it may start no program and gain no right.
  if qemu-system-x86_64 -help 2> /dev/null | grep -e '-sandbox' > /dev/null; then
    VM_ARGS+=(-sandbox "on,spawn=deny,elevateprivileges=deny")
    echo "macos-vm: qemu is sandboxed"
  fi
  vm_start -drive "id=hd,if=none,format=qcow2,cache=unsafe,discard=unmap,file=$vm/disk.qcow2" \
    -device "ide-hd,bus=sata.4,drive=hd,rotation_rate=1"
  vm_watch_memory
  vm_known_host "$image/ssh_host.pub"
  vm_wait_login || vm_give_up "the virtual machine did not come up"
fi

# sshd reads its settings anew for each connection, so the next one sees the change.
install_key() {
  vm_ssh_password 'set -e; umask 077; mkdir -p ~/.ssh; cat > ~/.ssh/authorized_keys
    printf "PasswordAuthentication no\nKbdInteractiveAuthentication no\n" | sudo tee /etc/ssh/sshd_config.d/000-macos-vm.conf > /dev/null
    sudo chmod 644 /etc/ssh/sshd_config.d/000-macos-vm.conf' < "$vm/id_ed25519.pub"
}
bounded "$MACOS_VM_TRY_LIMIT" install_key || vm_give_up "the run's key could not be installed in the guest"
bounded "$MACOS_VM_TRY_LIMIT" vm_ssh 'sw_vers; uname -m' || vm_give_up "the run's key does not open the guest"
if bounded "$MACOS_VM_TRY_LIMIT" vm_ssh_password true > /dev/null 2>&1; then
  vm_give_up "the guest still takes the image's password"
fi
if [ "$screen" != none ]; then
  bash "$here/screen_arm64.sh" "$image" "$system" "$vm" "$cpus" "$memory" "$port" "$screen" ||
    vm_give_up "the machine did not get its screen; the lines above say why"
fi
# What the row runs in, by the guest's own word. Another major version than the row's is
# red here, before the row. stop_macos_vm.sh prints the line again at the row's end.
if [ -n "${MACOS_VM_MACOS:-}" ]; then
  said="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh 'sw_vers -productVersion; xcodebuild -version 2>/dev/null || true')" ||
    vm_give_up "the guest did not say which macOS it runs"
  macos="$(sed -n 1p <<< "$said")"
  [ "${macos%%.*}" = "$MACOS_VM_MACOS" ] ||
    vm_give_up "the row asks for macOS $MACOS_VM_MACOS, and the machine runs macOS ${macos:-unknown}"
  xcode="$(awk '$1 == "Xcode" { print $2; exit }' <<< "$said")"
  printf 'macOS %s, %s\n' "$macos" "${xcode:+Xcode }${xcode:-no Xcode}" > "$vm/system"
  echo "macos-vm: the row runs in $(cat "$vm/system")"
fi

# qemu runs on without the file of its translated code, and then every start of the machine
# translates all anew. It says so in its log alone, so the job's log says it too.
lost="$(grep -m1 -F 'rootstock: no translation file' "$vm/qemu.log" || true)"
[ -z "$lost" ] ||
  echo "::warning::macos-vm: qemu has no file for its translated code, so every start of the machine translates all anew:${lost##*no translation file:}"
echo "macos-vm: up"
write_result dir "$vm"
write_result port "$port"
