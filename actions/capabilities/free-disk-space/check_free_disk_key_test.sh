#!/usr/bin/env bash
# Proves check_free_disk_key.sh: a row that reclaims the disk and boots a phone on
# a Linux runner is refused, naming both keys; each row that leaves one of them
# out, a phone inside the Mac, and another system pass.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# check <status> VAR=value...
check() {
  local want="$1" code=0
  shift
  env -i PATH="$PATH" "$@" bash "$here/check_free_disk_key.sh" > "$dir/out" 2>&1 || code=$?
  [ "$code" = "$want" ] || fail "exit $code, expected $want for $*: $(cat "$dir/out")"
}

both=(ROW_FREE_DISK_SPACE=true ROW_ANDROID_EMULATOR=true RUNNER_OS=Linux)
check 1 "${both[@]}"
grep -F "free-disk-space and android-emulator" "$dir/out" > /dev/null || fail "the message names not both keys: $(cat "$dir/out")"
grep -F "take free-disk-space out" "$dir/out" > /dev/null || fail "the message says not what to take out: $(cat "$dir/out")"
ok "a phone on the runner with the disk reclaimed is refused"
check 1 "${both[@]}" ROW_MACOS_VM=x64
check 1 "${both[@]}" ROW_MACOS_VM=arm64
ok "a row of a virtual Mac whose phone is on the runner is refused too"
check 0 "${both[@]}" ROW_MACOS_VM=x64 ROW_ANDROID_ACCEL=none
ok "a phone inside the Mac passes"
check 0 ROW_FREE_DISK_SPACE=false ROW_ANDROID_EMULATOR=true RUNNER_OS=Linux
check 0 ROW_FREE_DISK_SPACE=true ROW_ANDROID_EMULATOR=false RUNNER_OS=Linux
check 0 ROW_FREE_DISK_SPACE=true ROW_ANDROID_EMULATOR=true RUNNER_OS=macOS
check 0 ROW_FREE_DISK_SPACE=true ROW_ANDROID_EMULATOR=true RUNNER_OS=Windows
ok "a row with one of the keys alone, and another system, pass"

echo "check_free_disk_key_test: all cases pass"
