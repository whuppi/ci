#!/usr/bin/env bash
# Proves what of the caller's environment reaches qemu under the closed group: the
# variables VM_QEMU_ENV names, each one, and no other. The sudo here does as
# sudo-rs does: it clears the environment, ignores -E, and hands on only what
# --preserve-env= names. Offline.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/vm"
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
list=""
case "$1" in
  --preserve-env=*) list="${1#*=}"; shift ;;
  -E) shift ;;
esac
keep=()
IFS=, read -ra names <<< "$list"
for name in ${names[@]+"${names[@]}"}; do
  if [ -n "${!name+set}" ]; then keep+=("$name=${!name}"); fi
done
exec env -i PATH="$PATH" ${keep[@]+"${keep[@]}"} "$@"
STUB
printf '#!/usr/bin/env bash\nwhile [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n' > "$dir/bin/setpriv"
printf '#!/usr/bin/env bash\nenv > "%s"\nexec sleep 5\n' "$dir/seen" > "$dir/bin/qemu"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/bin/setfacl"
chmod +x "$dir/bin/sudo" "$dir/bin/setpriv" "$dir/bin/qemu" "$dir/bin/setfacl"

names=(HOME REIMS_VGPU_WINDOW REIMS_VGPU_LOG REIMS_VGPU_LINUX_FLOOR VK_DRIVER_FILES)
(
  export PATH="$dir/bin:$PATH" VM_NET_USER=997:997 VM_QEMU="$dir/bin/qemu" MACOS_VM_START_PAUSE=0.5
  export HOME="$dir/home" REIMS_VGPU_WINDOW=0 REIMS_VGPU_LOG=info REIMS_VGPU_LINUX_FLOOR=cpu VK_DRIVER_FILES="$dir/icd"
  export MACOS_VM_IMAGE_KEY=sealed SOME_CREDENTIAL=sealed REIMS_VGPU_OTHER=1
  vm="$dir/vm"
  # shellcheck source=actions/capabilities/macos-vm/macos_vm_lib.sh
  source "$here/macos_vm_lib.sh"
  VM_ARGS=(-nothing)
  vm_start
  kill "$(cat "$vm/pid")" 2> /dev/null || true  # passes: the stub may have ended already
) > "$dir/out" 2>&1 || fail "vm_start failed: $(cat "$dir/out")"
[ -s "$dir/seen" ] || fail "qemu did not start: $(cat "$dir/out")"

for name in "${names[@]}"; do
  grep -q "^$name=." "$dir/seen" || fail "$name did not reach qemu"
done
grep -Fx "HOME=$dir/vm/qemu" "$dir/seen" > /dev/null || fail "qemu's HOME is not its own folder: $(grep '^HOME=' "$dir/seen")"
ok "each variable on the list reaches qemu, HOME as its own folder"
for name in MACOS_VM_IMAGE_KEY SOME_CREDENTIAL REIMS_VGPU_OTHER; do
  if grep -q "^$name=" "$dir/seen"; then fail "$name reached qemu, and it is not on the list"; fi
done
ok "a variable not on the list does not reach qemu, whatever its name says"

# sudo that takes longer than the pause, as on a busy runner: qemu's pid comes late.
sed -i.bak 's/^list=""$/sleep 1\nlist=""/' "$dir/bin/sudo"
rm -f "$dir/vm/pid"
(
  export PATH="$dir/bin:$PATH" VM_NET_USER=997:997 VM_QEMU="$dir/bin/qemu" MACOS_VM_START_PAUSE=0.1
  vm="$dir/vm"
  # shellcheck source=actions/capabilities/macos-vm/macos_vm_lib.sh
  source "$here/macos_vm_lib.sh"
  VM_ARGS=(-nothing)
  vm_start
  kill "$(cat "$vm/pid")" 2> /dev/null || true  # passes: the stub may have ended already
) > "$dir/out" 2>&1 || fail "a qemu whose pid came after the pause was judged dead: $(cat "$dir/out")"
ok "a pid that comes after the pause is waited for"

echo "vm_start_test: all cases pass"
