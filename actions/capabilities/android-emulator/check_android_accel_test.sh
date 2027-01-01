#!/usr/bin/env bash
# Proves check_android_accel.sh: no key passes anywhere; `none` passes on an Intel
# Mac and in the x64 machine alone; every other value, system and a row with no
# phone is refused by name.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# check <status> <text, or -> VAR=value...
check() {
  local want="$1" text="$2" code=0
  shift 2
  env -i PATH="$PATH" "$@" bash "$here/check_android_accel.sh" > "$dir/out" 2>&1 || code=$?
  [ "$code" = "$want" ] || fail "exit $code, expected $want for $*: $(cat "$dir/out")"
  [ "$text" = - ] || grep -F -- "$text" "$dir/out" > /dev/null || fail "'$text' not printed for $*: $(cat "$dir/out")"
}

phone=(ROW_ANDROID_EMULATOR=true ROW_ANDROID_ACCEL=none)
check 0 - ROW_ANDROID_EMULATOR=true RUNNER_OS=Linux RUNNER_ARCH=X64
ok "a row with no android-accel passes anywhere"
check 0 - "${phone[@]}" RUNNER_OS=macOS RUNNER_ARCH=X64
check 0 - "${phone[@]}" ROW_MACOS_VM=x64 RUNNER_OS=Linux RUNNER_ARCH=X64
ok "none passes on an Intel Mac and in the x64 machine"
check 1 "on an Intel Mac or in the x64 machine" "${phone[@]}" RUNNER_OS=Linux RUNNER_ARCH=X64
check 1 "on an Intel Mac or in the x64 machine" "${phone[@]}" RUNNER_OS=macOS RUNNER_ARCH=ARM64
check 1 "the row's machine is arm64" "${phone[@]}" ROW_MACOS_VM=arm64 RUNNER_OS=Linux RUNNER_ARCH=X64
ok "none is refused on Linux, on an arm64 Mac and in the arm64 machine"
check 1 "android-accel is empty or 'none', got 'hypervisor'" ROW_ANDROID_EMULATOR=true ROW_ANDROID_ACCEL=hypervisor
check 1 "needs android-emulator: true" ROW_ANDROID_ACCEL=none ROW_MACOS_VM=x64
ok "another value, and a row with no phone, are refused by name"

echo "check_android_accel_test: all cases pass"
