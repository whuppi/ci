#!/usr/bin/env bash
# Tests: run_row_in_macos_vm.sh
# Proves run_row_in_macos_vm.sh offline: a stub of ssh stands in for the guest. The
# row's exit code is passed on, and a lost connection, a missing exit code, a guest that
# says something else than ssh, a setup that fails or hangs, results that cannot be
# copied and a key the guest cannot serve are all red.
# Run by `make test-tools`.
set -euo pipefail

real="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$real/../../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/vm" "$dir/work"

# The scripts run in a copy of their tree with a short key list; the real list is
# guest_macos_setup_test.sh's.
here="$dir/ci/actions/capabilities/macos-vm"
mkdir -p "$here" "$dir/ci/actions/row-run" "$dir/ci/tool/ci"
cp "$real"/*.sh "$here/"
cp "$root/actions/row-run/row_limit.sh" "$dir/ci/actions/row-run/"
cp "$root/tool/ci/capability_lib.sh" "$root/tool/ci/wait_lib.sh" "$dir/ci/tool/ci/"
printf 'make\nfvm\ttrue\nlinux-packages\n' > "$dir/ci/tool/row_keys.txt"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
for last; do :; done
echo "$last" >> "$CALLS"
case "$last" in
  *"-xf -"*) cat > /dev/null ;;
  *-setup.sh) sleep "${SETUP_SLEEP:-0}"; exit "${SETUP_EXIT:-0}" ;;
  "cat /Users/runner/"*.exit) [ -z "${GUEST_SAID:-}" ] || echo "$GUEST_SAID" ;;
  "test -d"*) exit "${RESULTS:-1}" ;;
  *"-cf - ."*) exit 255 ;;
  "bash -l /Users/runner/row-"*) exit "${SSH_EXIT:-0}" ;;
esac
STUB
chmod +x "$dir/bin/ssh"
echo 1 > "$dir/vm/pid"
echo 2222 > "$dir/vm/port"
echo "a line of qemu" > "$dir/vm/qemu.log"

# run <expected exit> [VAR=value...]
run() {
  local want="$1" got=0
  shift
  : > "$dir/calls"
  (cd "$dir/work" && env PATH="$dir/bin:$PATH" CALLS="$dir/calls" MACOS_VM_DIR="$dir/vm" ROW_TIMEOUT=5 INPUTS_ENV_FILE="" \
    MACOS_VM_COPY_LIMIT=60 MACOS_VM_RESULTS_LIMIT=20 "$@" bash "$here/run_row_in_macos_vm.sh" probe A=1) > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }

run 0 GUEST_SAID=0
has "$dir/calls" ".sh probe"
ok "a target that passes is a pass"
run 7 SSH_EXIT=7 GUEST_SAID=7
ok "the target's exit code is passed on"

run 1 SSH_EXIT=255
has "$dir/out" "the connection was lost"
ok "a connection lost in the middle of the target is red"
run 1 SSH_EXIT=255 GUEST_SAID=0
ok "a lost connection is red even when the guest says 0"
run 1 SSH_EXIT=0
has "$dir/out" "no exit code"
ok "ssh that ends with 0 and no exit code of the guest is red"
run 1 SSH_EXIT=0 GUEST_SAID=3
ok "ssh that ends with 0 while the guest says 3 is red"

run 1 SETUP_EXIT=1 GUEST_SAID=0
if grep -F ".sh probe" "$dir/calls" > /dev/null; then fail "the target ran after a failed setup"; fi
ok "a failed setup is red, and the target does not run"
run 1 SETUP_SLEEP=30 MACOS_VM_SETUP_LIMIT=1 GUEST_SAID=0
ok "a setup that hangs is red at its limit"
run 1 RESULTS=0 GUEST_SAID=0
has "$dir/out" "could not copy test-results/"
ok "results that cannot be copied back turn a pass red"

run 1 ROW_LINUX_PACKAGES=jq GUEST_SAID=0
has "$dir/out" "linux-packages"
[ ! -s "$dir/calls" ] || fail "something was sent to the guest before the keys were checked"
ok "a key the guest cannot serve is red by name, before anything is copied"
echo "run_row_in_macos_vm_test: all cases pass"
