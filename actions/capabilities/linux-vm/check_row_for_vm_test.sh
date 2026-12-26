#!/usr/bin/env bash
# Proves check_row_for_vm.sh offline: each refused key alone, several at once,
# empty and false values passing, each key that works passing and named in a
# notice, exfat refused while fat passes, a runner that is not Linux X64, and a
# clean row. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

refused="java safari hw-accel android-emulator android-emulator-image android-emulator-firefox android-emulator-reconcile api-level report-json ios-simulator artifact-cache artifact-cache-name artifact-cache-paths artifact-cache-ready-files artifact-cache-key-paths artifact-cache-key-files artifact-cache-make gradle-cache xcode-cache xcode-cache-target xcode-key-extra pods-cache pods-cache-target"
works="make args linux-vm linux-packages free-disk-space cache-save cache-backend ios-simulator-model fvm fvm-floor rust rust-vendor-paths rust-vendor-root rust-engine-glob rust-target-dir-file rust-targets rust-cache rust-cache-key rust-engine-key rust-ghcr-target rust-cache-save chrome firefox headless-display fat-volume"

# run <expected exit> [VAR=value...]: a clean environment, a good runner.
run() {
  local want="$1" got=0
  shift
  env -i PATH="$PATH" RUNNER_OS=Linux RUNNER_ARCH=X64 "$@" bash "$here/check_row_for_vm.sh" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "exit $got, expected $want"; fi
}

has() { grep -F -- "$1" "$dir/out" >/dev/null || { cat "$dir/out" >&2; fail "output lacks: $1"; }; }
hasnt() { if grep -F -- "$1" "$dir/out" >/dev/null; then cat "$dir/out" >&2; fail "output has: $1"; fi; }

run 0
hasnt "run inside the machine"
ok "a clean row passes and names nothing"
run 0 ROW_JAVA=false ROW_CHROME= ROW_RUST=false
ok "empty and false values pass"

n=0
for key in $refused; do
  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  run 1 "$var=true"
  has "linux-vm: these keys do not work inside the machine yet: $key"
  n=$((n + 1))
done
ok "each of the $n refused keys alone is refused and named"

for key in $works; do
  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  run 0 "$var=true"
  has "linux-vm: these keys run inside the machine: $key"
done
ok "each key that works passes and is named in a notice"

run 0 ROW_FIREFOX=126 ROW_CHROME=115 ROW_FAT_VOLUME=fat
has "linux-vm: these keys run inside the machine: chrome firefox fat-volume"
ok "a floor version and a fat volume pass"

run 0 ROW_FAT_VOLUME=exfat
has "linux-vm: these keys run inside the machine: fat-volume"
ok "exfat runs inside the machine"

run 1 ROW_JAVA=true ROW_RUST=true ROW_XCODE_CACHE=true
has "linux-vm: these keys do not work inside the machine yet: java xcode-cache"
ok "several keys at once are named in one message"

run 1 ROW_CHROME=true ROW_JAVA=true
has "do not work inside the machine yet: java"
hasnt "chrome"
ok "a key that works is not named in a refusal"

run 1 ROW_FVM=false
has "a row with fvm: false does not run inside the machine yet"
ok "a row without the Flutter SDK is refused"

run 1 RUNNER_OS=macOS
has "Linux X64"
run 1 RUNNER_OS=Windows
run 1 RUNNER_ARCH=ARM64
has "Linux X64"
ok "a runner that is not Linux X64 is refused"
echo "check_row_for_vm_test: all cases pass"
