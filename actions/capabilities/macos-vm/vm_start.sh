# shellcheck shell=bash
# The start of qemu (vm_start, which macos_vm_lib.sh sources), under the group whose
# way to the host is closed (tool/ci/close_host.sh) when the machine runs a package's
# code. It takes VM_ARGS, vm, VM_QEMU, VM_GROUP and VM_NET_GROUP from the caller.

# The variables of the caller that cross sudo to qemu, and no other: screen_lib.sh's
# settings of the screen, and HOME, where Mesa, which draws it, keeps its cache. Each
# is named, since sudo-rs, Ubuntu 26.04's sudo, ignores -E.
VM_QEMU_ENV=HOME,REIMS_VGPU_WINDOW,REIMS_VGPU_LOG,REIMS_VGPU_LINUX_FLOOR,VK_DRIVER_FILES

vm_start() {
  local pid code=0 how
  : "${vm:?vm_start: the caller sets vm to the folder of the machine}"
  mkdir -p "$vm/shots"
  rm -f "$vm/monitor" "$vm/pid"
  (
    # The group counts the memory a program takes after it joined, so qemu starts inside.
    if [ -n "${VM_GROUP:-}" ]; then sh -c 'echo "$PPID"' | sudo tee "$VM_GROUP/cgroup.procs" > /dev/null; fi
    # With VM_NET_GROUP (tool/ci/close_host.sh) qemu runs under that group, and writes its own pid.
    if [ -n "${VM_NET_GROUP:-}" ]; then
      exec sudo --preserve-env="$VM_QEMU_ENV" setpriv --reuid="$(id -u)" --regid="$VM_NET_GROUP" --init-groups -- \
        sh -c 'echo "$$" > "$0"; exec nohup "$@"' "$vm/pid" "${VM_QEMU:-qemu-system-x86_64}" "${VM_ARGS[@]}" "$@"
    fi
    exec nohup "${VM_QEMU:-qemu-system-x86_64}" "${VM_ARGS[@]}" "$@"
  ) > "$vm/qemu.log" 2>&1 < /dev/null &
  pid=$!; [ -n "${VM_NET_GROUP:-}" ] || printf '%s\n' "$pid" > "$vm/pid"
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
