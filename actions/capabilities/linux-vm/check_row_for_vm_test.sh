#!/usr/bin/env bash
# Proves check_row_for_vm.sh offline: each refused key alone, several at once, empty
# and false values passing, a runner that is not Linux X64, and a clean row.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

keys="java chrome firefox safari headless-display hw-accel android-emulator ios-simulator fat-volume rust prebuilt gradle-cache xcode-cache pods-cache"

# run <expected exit> [VAR=value...]: a clean environment, a good runner.
run() {
  local want="$1" got=0
  shift
  env -i PATH="$PATH" RUNNER_OS=Linux RUNNER_ARCH=X64 "$@" bash "$here/check_row_for_vm.sh" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}

has() { grep -F -- "$1" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "output lacks: $1"; }; }

run 0
ok "a clean row passes"
run 0 ROW_JAVA=false ROW_CHROME= ROW_RUST=false
ok "empty and false values pass"

for key in $keys; do
  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  run 1 "$var=true"
  has "linux-vm: these keys do not work inside the machine yet: $key"
done
ok "each of the fourteen keys alone is refused and named"

run 1 ROW_FAT_VOLUME=exfat
has "fat-volume"
ok "a value other than true, such as exfat, counts as set"

run 1 ROW_JAVA=true ROW_RUST=true ROW_XCODE_CACHE=true
has "linux-vm: these keys do not work inside the machine yet: java rust xcode-cache"
ok "several keys at once are named in one message"

run 1 RUNNER_OS=macOS
has "Linux X64"
run 1 RUNNER_OS=Windows
run 1 RUNNER_ARCH=ARM64
has "Linux X64"
ok "a runner that is not Linux X64 is refused"
echo "check_row_for_vm_test: all cases pass"
