# shellcheck shell=bash
# The functions the scripts of this folder share: the call of qemu, the machine's
# monitor and screen, the web server a guest is set up from, and ssh into the guest.
#
# Source it after setting `vm`, the folder of one machine, as an absolute path. It
# sources tool/ci/capability_lib.sh and macos_vm_limits.sh. In the folder: pid, port, held, memory, monitor (qemu's control
# socket), qemu.log, known_hosts, id_ed25519, shots/last.png and the other screens;
# while an image is built also web/ (what the guest may fetch), posts/ (the last text
# the guest posted under each name) and guest.log (all of them).
#
#   vm_fail <text>            prints an error and ends the script
#   vm_need_numbers <NAME=value…>
#                             ends the script when a value is no whole number
#   image_files <x64|arm64>   prints the names of an image folder's files; the first is
#                             `arch`, a file that holds that word. For arm64 it is the
#                             emulator's folder, since its system is pulled apart
#   image_arch <folder>       prints that word, or ends the script
#   vm_args <cpus> <MB> <port> <code> <vars> <opencore>
#                             fills the array VM_ARGS with the machine every script
#                             starts: firmware, OpenCore, network, screen, no disk
#   vm_start <qemu args…>     starts qemu (the program VM_QEMU, else qemu-system-x86_64)
#                             with VM_ARGS and the arguments
#                             With VM_GROUP, a control group vm_no_swap made, qemu runs in it
#   vm_no_swap                makes a control group whose memory never goes to the host's
#                             swap and sets VM_GROUP; status 1 when the host refuses
#   vm_watch_memory           starts watch_memory.sh beside the machine just started
#   vm_host_memory            prints the host's free memory and its used swap, in MiB, or
#                             nothing on a host that is no Linux
#   vm_alive                  succeeds while qemu runs
#   vm_say <command>          gives qemu's monitor one command
#   vm_shot <name>            saves the screen as shots/<name>.png and shots/last.png
#   vm_quit                   ends qemu now
#   vm_wait_end               waits until qemu ended by itself; status 1 at the limit
#   vm_report                 names the last screen and prints the end of qemu's log
#   vm_last_words             prints the last line of qemu's log, or `nothing`
#   vm_give_up <text>         saves a last screen, reports, ends qemu and the script
#   vm_known_host <file>      records the guest's host key, read from a .pub file
#   vm_ssh_command            fills the array VM_SSH with ssh into the guest, with the
#                             run's own key
#   vm_ssh <command>          runs a command in the guest with that key
#   vm_ssh_password <command> the same with the image's password
#   vm_hold                   opens one connection that stays until the machine ends. With
#                             nobody logged in at the screen, macOS may end a user's services,
#                             a booted iOS simulator among them, after the last one closes
#   vm_wait_login             waits until the password login works; status 1, with a
#                             line that says why, when the machine ends or time is up
#   vm_recovery <name>        picks the recovery system in the boot menu, opens its
#                             terminal and saves its screen
#   vm_type <text>            types the text and the return key
#   vm_serve                  serves web/ to the guest and keeps what it posts; the
#                             server's process id goes to server.pid

lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$lib_dir/../../../tool/ci/capability_lib.sh"
source "$lib_dir/macos_vm_limits.sh"

vm_fail() {
  echo "::error::macos-vm: $*" >&2
  exit 1
}

vm_need_numbers() {
  local pair
  for pair in "$@"; do
    case "${pair#*=}" in
      '' | *[!0-9]*) vm_fail "${pair%%=*} must be a whole number, got '${pair#*=}'" ;;
    esac
  done
}

image_files() {
  case "$1" in
    x64) printf '%s\n' arch OVMF_CODE.fd OVMF_VARS.fd OpenCore.qcow2 ssh_host.pub disk.qcow2 ;;
    arm64) printf '%s\n' arch qemu-system-aarch64 rootstock.bin ambrosia.bin Config.cpio packages.txt ;;
    *) vm_fail "the arch is x64 or arm64, got '$1'" ;;
  esac
}

image_arch() {
  local arch
  [ -f "$1/arch" ] || vm_fail "$1 holds no file named arch, so it is no image folder"
  arch="$(cat "$1/arch")"
  case "$arch" in x64 | arm64) ;; *) vm_fail "$1/arch says '$arch'; it must say x64 or arm64" ;; esac
  printf '%s' "$arch"
}

# The guest sees one Intel processor on every host, an AMD one too, so one image
# starts on both. Its own virtualization (vmx) is handed on only where the host has it.
vm_cpu() {
  local nested=""
  if grep -w vmx /proc/cpuinfo > /dev/null; then nested=",+vmx"; fi
  printf '%s' "Skylake-Client,-hle,-rtm,kvm=on,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on,+ssse3,+sse4.2,+popcnt,+avx,+aes,+xsave,+xsaveopt,check$nested"
}

vm_args() {
  local cpus="$1" memory="$2" port="$3" code="$4" vars="$5" opencore="$6"
  VM_ARGS=(
    -enable-kvm -cpu "$(vm_cpu)" -m "$memory" -smp "$cpus,cores=$cpus,sockets=1" -machine q35
    -device "qemu-xhci,id=xhci" -device "usb-kbd,bus=xhci.0" -device "usb-tablet,bus=xhci.0"
    -device "isa-applesmc,osk=ourhardworkbythesewordsguardedpleasedontsteal(c)AppleComputerInc"
    -drive "if=pflash,format=raw,readonly=on,file=$code"
    -drive "if=pflash,format=raw,file=$vars"
    -smbios "type=2"
    -device "ich9-ahci,id=sata"
    -drive "id=oc,if=none,format=qcow2,file=$opencore" -device "ide-hd,bus=sata.2,drive=oc"
    -netdev "user,id=net0,ipv6=off,hostfwd=tcp:127.0.0.1:$port-:22"
    -device "virtio-net-pci,netdev=net0,mac=52:54:00:c9:18:27"
    -device vmware-svga -display none -monitor "unix:$vm/monitor,server,nowait"
  )
  printf '%s\n' "$port" > "$vm/port"
}

vm_start() {
  local pid code=0 how
  mkdir -p "$vm/shots"
  rm -f "$vm/monitor" "$vm/pid"
  (
    # The group counts the memory a program takes after it joined, so qemu starts inside.
    if [ -n "${VM_GROUP:-}" ]; then sh -c 'echo "$PPID"' | sudo tee "$VM_GROUP/cgroup.procs" > /dev/null; fi
    # With VM_NET_GROUP (tool/ci/close_host.sh) qemu runs under that group, and writes its own pid.
    if [ -n "${VM_NET_GROUP:-}" ]; then
      exec sudo -E setpriv --reuid="$(id -u)" --regid="$VM_NET_GROUP" --init-groups -- \
        sh -c 'echo "$$" > "$0"; exec nohup "$@"' "$vm/pid" "${VM_QEMU:-qemu-system-x86_64}" "${VM_ARGS[@]}" "$@"
    fi
    exec nohup "${VM_QEMU:-qemu-system-x86_64}" "${VM_ARGS[@]}" "$@"
  ) > "$vm/qemu.log" 2>&1 < /dev/null &
  pid=$!; [ -n "${VM_NET_GROUP:-}" ] || printf '%s\n' "$pid" > "$vm/pid"
  sleep "$MACOS_VM_START_PAUSE"
  if ! vm_alive; then
    wait "$pid" || code=$?   # A signal writes nothing, so the exit code is the reason.
    how="exit code $code"   # 255 is above 128 too, and no signal has that number.
    if [ "$code" -gt 128 ] && kill -l "$((code - 128))" > /dev/null 2>&1; then how="signal $(kill -l "$((code - 128))")"; fi
    vm_report
    vm_fail "qemu ended right after its start, by $how; it said: $(vm_last_words)"
  fi
}

vm_no_swap() {
  local group="${MACOS_VM_CGROUP:-/sys/fs/cgroup/macos-vm}"
  sudo mkdir -p "$group" || return 1
  echo 0 | sudo tee "$group/memory.swap.max" > /dev/null || return 1
  VM_GROUP="$group"
}

vm_watch_memory() {
  bash "$(dirname "${BASH_SOURCE[0]}")/watch_memory.sh" --start "$vm"
}

vm_host_memory() {
  local from="${MACOS_VM_MEMINFO:-/proc/meminfo}"
  [ -r "$from" ] || return 0  # passes: the caller sees that nothing was printed
  awk '/^MemAvailable:/ { a = $2 } /^SwapTotal:/ { t = $2 } /^SwapFree:/ { f = $2 }
    END { printf "%d %d\n", a / 1024, (t - f) / 1024 }' "$from"
}

vm_alive() {
  [ -f "$vm/pid" ] && kill -0 "$(cat "$vm/pid")" 2>/dev/null
}

vm_say() {
  printf '%s\n' "$1" | socat -T 5 - "UNIX-CONNECT:$vm/monitor" > /dev/null
}

# A screen that cannot be saved is no fault of the guest: status 1, never an exit.
vm_shot() {
  rm -f "$vm/screen.ppm"
  vm_say "screendump $vm/screen.ppm" 2>/dev/null || return 1
  sleep 1
  convert "$vm/screen.ppm" -resize 50% "$vm/shots/$1.png" 2>/dev/null || return 1
  cp "$vm/shots/$1.png" "$vm/shots/last.png"
}

vm_quit() {
  vm_say quit 2>/dev/null || true
  sleep 3
  if vm_alive; then kill -9 "$(cat "$vm/pid")" 2>/dev/null || true; fi
  rm -f "$vm/pid"
}

vm_wait_end() {
  local deadline
  deadline="$(clock_at "$MACOS_VM_END_LIMIT")"
  while vm_alive; do
    if clock_past "$(clock_at)" "$deadline"; then return 1; fi
    sleep 2
  done
}

# The last line qemu wrote that is not empty.
vm_last_words() {
  local line
  line="$(awk 'NF { line = $0 } END { print line }' "$vm/qemu.log" 2>/dev/null)"
  printf '%s' "${line:-nothing}"
}

vm_report() {
  if [ -f "$vm/shots/last.png" ]; then
    echo "macos-vm: the last screen is $vm/shots/last.png" >&2
  else
    echo "macos-vm: no screen was saved" >&2
  fi
  # Both logs hold the guest's lines, so each is marked and none is a command.
  echo "macos-vm: the end of $vm/qemu.log:" >&2
  tail -n 50 "$vm/qemu.log" | sed 's/^/| /' >&2 || true
  if [ -f "$vm/serial.log" ]; then
    echo "macos-vm: the end of $vm/serial.log:" >&2
    tail -n 50 "$vm/serial.log" | cut -c1-300 | tr '\r' ' ' | sed 's/^/| /' >&2 || true
  fi
}

vm_give_up() {
  vm_shot failed || true
  vm_report
  vm_quit
  vm_fail "$*"
}

vm_known_host() {
  local key
  key="$(awk '$1 == "ssh-ed25519" && $2 ~ /^[A-Za-z0-9+\/=]+$/ { print $1 " " $2 }' "$1" | sed -n 1p)"
  [ -n "$key" ] || vm_fail "$1 holds no ssh-ed25519 host key, so the guest could not be told from another machine"
  printf '[127.0.0.1]:%s %s\n' "$(cat "$vm/port")" "$key" > "$vm/known_hosts"
}

# The options of every connection. The guest's host key is always checked.
vm_ssh_options() {
  SSH_OPTIONS=(
    -F /dev/null -p "$(cat "$vm/port")" -o "UserKnownHostsFile=$vm/known_hosts" -o StrictHostKeyChecking=yes
    -o LogLevel=ERROR -o "ConnectTimeout=$MACOS_VM_TRY_LIMIT"
    -o ServerAliveInterval=30 -o "ServerAliveCountMax=$((MACOS_VM_LOST_LIMIT / 30))"
  )
}

vm_ssh_command() {
  vm_ssh_options
  VM_SSH=(ssh "${SSH_OPTIONS[@]}" -i "$vm/id_ed25519" -o IdentitiesOnly=yes -o BatchMode=yes runner@127.0.0.1)
}

vm_ssh() {
  vm_ssh_command
  "${VM_SSH[@]}" "$@"
}

# The password is the user's own name and no secret: ssh listens on 127.0.0.1 only, and
# boot_macos_vm.sh turns the password login off. VM_LOGIN names another user than
# runner while an arm64 system gets its user.
vm_ssh_password() {
  local user="${VM_LOGIN:-runner}"
  vm_ssh_options
  SSHPASS="$user" sshpass -e ssh "${SSH_OPTIONS[@]}" -o PubkeyAuthentication=no \
    -o PreferredAuthentications=password,keyboard-interactive -o NumberOfPasswordPrompts=1 "$user@127.0.0.1" "$@"
}

vm_hold() {
  vm_ssh_command
  nohup "${VM_SSH[@]}" 'while :; do sleep 60; done' > /dev/null 2>&1 < /dev/null &
  printf '%s\n' "$!" > "$vm/held"
}

vm_wait_login() {
  local deadline
  deadline="$(clock_at "$MACOS_VM_LOGIN_LIMIT")"
  while :; do
    if ! vm_alive; then
      echo "::error::macos-vm: the virtual machine ended before ssh answered" >&2
      return 1
    fi
    if bounded "$MACOS_VM_TRY_LIMIT" vm_ssh_password true > /dev/null 2>&1; then return 0; fi  # passes: the guest answered
    vm_shot login || true
    if clock_past "$(clock_at)" "$deadline"; then
      echo "::error::macos-vm: ssh did not answer within $MACOS_VM_LOGIN_LIMIT seconds" >&2
      return 1
    fi
    sleep "$(clock_nap "$MACOS_VM_LOGIN_PAUSE" "$deadline")"
  done
}

vm_recovery() {
  sleep "$MACOS_VM_MENU_PAUSE"
  vm_say "sendkey right"
  sleep 1
  vm_say "sendkey ret"
  sleep "$MACOS_VM_RECOVERY_PAUSE"
  vm_say "sendkey meta_l-shift-t"
  sleep "$MACOS_VM_TERMINAL_PAUSE"
  vm_shot "$1" || true
}

vm_type() {
  python3 "$lib_dir/type_keys.py" "$vm/monitor" "$1"
}

vm_serve() {
  mkdir -p "$vm/web" "$vm/posts"
  nohup python3 "$lib_dir/serve_guest.py" "$vm" > "$vm/guest.log" 2>&1 < /dev/null &
  printf '%s\n' "$!" > "$vm/server.pid"
  sleep 1
  kill -0 "$(cat "$vm/server.pid")" 2>/dev/null || { cat "$vm/guest.log" >&2; vm_fail "the web server for the guest did not start"; }
}
