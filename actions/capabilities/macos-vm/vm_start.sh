# shellcheck shell=bash
# The start of qemu (vm_start, which macos_vm_lib.sh sources), as the user that holds
# nothing and whose way to the host is closed (tool/ci/close_host.sh) when the machine
# runs a package's code. It takes VM_ARGS, vm, VM_QEMU, VM_GROUP, VM_NET_USER
# (<uid>:<gid>), VM_READ_DIRS (folders that user reads) and VM_WRITE_DIRS (folders it makes
# files in, besides $vm/qemu), both split at spaces, from the caller. Of the state folder
# $vm/qemu is the one it writes: the monitor's socket and its HOME are there, and the files
# the runner itself reads or runs stay outside it. A folder of VM_WRITE_DIRS holds only what
# qemu itself makes and reads (the translated code, boot_arm64.sh).

# The variables of the caller that cross sudo to qemu, and no other: screen_lib.sh's
# settings of the screen, and HOME, where Mesa, which draws it, keeps its cache. Each
# is named, since sudo-rs, Ubuntu 26.04's sudo, ignores -E.
VM_QEMU_ENV=HOME,REIMS_VGPU_WINDOW,REIMS_VGPU_LOG,REIMS_VGPU_LINUX_FLOOR,VK_DRIVER_FILES

# vm_grant <qemu args…>: what the machine's user may read and write, before it starts.
# It writes the files of the state folder that qemu's words name, its pid and the
# screen's picture, and reads the folders of VM_READ_DIRS.
vm_grant() {
  local word part grant=() dir
  : "${vm:?}" "${lib_dir:?vm_grant: macos_vm_lib.sh sources this file}"
  : > "$vm/pid"
  : > "$vm/screen.ppm"
  : > "$vm/serial.log"
  grant=(--write "$vm/qemu" --write "$vm/pid" --write "$vm/screen.ppm" --write "$vm/serial.log")
  for word in "${VM_ARGS[@]}" "$@"; do
    while IFS= read -r part; do
      part="${part#*=}"
      case "$part" in "$vm"/*) [ ! -f "$part" ] || grant+=(--write "$part") ;; esac
    done <<< "${word//,/$'\n'}"
  done
  for dir in ${VM_READ_DIRS:-}; do grant+=(--read "$dir"); done
  for dir in ${VM_WRITE_DIRS:-}; do grant+=(--write "$dir"); done
  bash "$lib_dir/../../../tool/ci/grant_access.sh" "${VM_NET_USER%:*}" "${grant[@]}"
}

vm_start() {
  local pid code=0 how
  : "${vm:?vm_start: the caller sets vm to the folder of the machine}"
  mkdir -p "$vm/shots" "$vm/qemu"
  rm -f "$vm/qemu/monitor" "$vm/pid"
  if [ -n "${VM_NET_USER:-}" ]; then vm_grant "$@"; fi
  (
    # The group counts the memory a program takes after it joined, so qemu starts inside.
    if [ -n "${VM_GROUP:-}" ]; then sh -c 'echo "$PPID"' | sudo tee "$VM_GROUP/cgroup.procs" > /dev/null; fi
    # With VM_NET_USER (tool/ci/close_host.sh) qemu runs as that user, and writes its own pid.
    if [ -n "${VM_NET_USER:-}" ]; then
      export HOME="$vm/qemu"
      exec sudo --preserve-env="$VM_QEMU_ENV" setpriv --reuid="${VM_NET_USER%:*}" --regid="${VM_NET_USER#*:}" --init-groups -- \
        sh -c 'echo "$$" > "$0"; exec nohup "$@"' "$vm/pid" "${VM_QEMU:-qemu-system-x86_64}" "${VM_ARGS[@]}" "$@"
    fi
    exec nohup "${VM_QEMU:-qemu-system-x86_64}" "${VM_ARGS[@]}" "$@"
  ) > "$vm/qemu.log" 2>&1 < /dev/null &
  pid=$!; [ -n "${VM_NET_USER:-}" ] || printf '%s\n' "$pid" > "$vm/pid"
  sleep "$MACOS_VM_START_PAUSE"
  # Under the group qemu writes its own pid, after sudo and setpriv: on a busy
  # runner that takes longer than the pause, and is no dead qemu. 30 s at the most.
  local waited=0
  while [ ! -s "$vm/pid" ] && [ "$waited" -lt 300 ] && ps -p "$pid" > /dev/null; do
    sleep 0.1
    waited=$((waited + 1))
  done
  if ! vm_alive; then
    wait "$pid" || code=$?   # A signal writes nothing, so the exit code is the reason.
    how="exit code $code"   # 255 is above 128 too, and no signal has that number.
    if [ "$code" -gt 128 ] && kill -l "$((code - 128))" > /dev/null 2>&1; then how="signal $(kill -l "$((code - 128))")"; fi
    vm_report
    vm_fail "qemu ended right after its start, by $how; it said: $(vm_last_words)"
  fi
}
